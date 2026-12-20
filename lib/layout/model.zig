//! The panel model: inputs only. Positions, boxes and rendered labels come
//! from `place.solve`, so the model stays the single source of truth.
//!
//! A panel holds regions, each a track: one flow of items (tiles, blanks,
//! runs of text or equations, hard breaks) poured through a list of
//! segments (rows or columns) at a pitch. A tile thicker than its segment
//! reaches into the ones after it, and their content flows around it. Each tile
//! is an instance of a tile prototype, which sets what tiles of its kind
//! share: the body and the face (the labelling surface) as insets, and the
//! tracks on the face its text is set in. A tile holds only what is its
//! own: its size, and what is in each of those tracks.
//!
//! Lengths are mm; tile sizes and gaps in a tile region are in pitch units
//! (u), so a 1.25u tile at 19.05 mm pitch is 23.8125 mm. Frames are y up.
//! Every change goes through an action function here, so the GUI, the CLI
//! and scripts make the same edits.

const std = @import("std");
const names = @import("names.zig");

const glyphic = @import("graven_glyphic");

const Allocator = std.mem.Allocator;
const geom = @import("graven_geom");
const keyboard = @import("graven_keys");
const art_ = @import("art.zig");
const figure_ = @import("figure.zig");
const linked_ = @import("linked.zig");
pub const process = @import("process.zig");
pub const manufacture = @import("manufacture.zig");
pub const sketch_ = @import("zparades_sketch");
pub const topo_ = @import("zparades");
const constrain_ = @import("constrain.zig");
const edit_ = @import("edit.zig");
pub const id_users = @import("id_users.zig");
pub const tags_ = @import("tags.zig");

/// A tile's ID: its own object ID.
pub const TileId = ObjectId;

/// An object's lasting identity: a panel, a label, a track, a piece of
/// line art or a group keeps its ID for as long as it exists, wherever it
/// moves, so references to it (groups, selections, later constraints) never
/// go stale as other objects come and go. A copy gets a new one.
pub const ObjectId = @import("graven_core").ObjectId;
const space_list_ = @import("space_list.zig");
pub const CoreId = @import("graven_core").Id;

/// A tile prototype's ID: its own object ID.
pub const PrototypeId = ObjectId;

/// Whether boxes `a` and `b` share any area (touching edges do not).
pub fn overlaps(a: geom.Box, b: geom.Box) bool {
    const tol = 1e-9;
    return a.x0 < b.x1 - tol and b.x0 < a.x1 - tol and a.y0 < b.y1 - tol and b.y0 < a.y1 - tol;
}

/// Whether box `a` lies inside box `b`, to within rounding.
pub fn within(a: geom.Box, b: geom.Box) bool {
    const tol = 1e-9;
    return a.x0 >= b.x0 - tol and a.y0 >= b.y0 - tol and a.x1 <= b.x1 + tol and a.y1 <= b.y1 + tol;
}
/// A text style's ID: its own object ID. `.none` means the document's
/// first style.
pub const StyleId = ObjectId;
/// The cap height, as a share of the em, that stands in for a style sized
/// by its em until its font is known: typical of text faces.
pub const cap_per_em = 0.7;

/// mm per point (1/72 in, as PostScript, PDF, OpenType and CSS have it).
pub const mm_per_pt = 25.4 / 72.0;

/// Where on an object's box its object origin is: low (left, bottom),
/// middle or high (right, top), on each axis. Choosing it never moves the
/// object; it says which point holds its position, and what a resize
/// keeps in place.
pub const Third = enum { low, mid, high };

pub const OriginPoint = struct {
    x: Third = .low,
    y: Third = .low,

    /// Where it is on box `b`.
    pub fn on(o: OriginPoint, b: geom.Box) geom.Point {
        const f = struct {
            fn f(t: Third, lo: f64, hi: f64) f64 {
                return switch (t) {
                    .low => lo,
                    .mid => (lo + hi) / 2,
                    .high => hi,
                };
            }
        }.f;
        return .{ .x = f(o.x, b.x0, b.x1), .y = f(o.y, b.y0, b.y1) };
    }
};

/// A feature of an object that constraints act on: an edge, a centre
/// line, or the line through its object origin, on one axis. Points are
/// pairs of these, one on each axis.
pub const Feature = enum {
    left,
    centre_x,
    right,
    origin_x,
    bottom,
    centre_y,
    top,
    origin_y,
    /// The first baseline: a label's (its anchor's), or a text track's
    /// first row's. Other objects have none.
    baseline,

    pub fn vertical(f: Feature) bool {
        return @backingInt(f) >= @backingInt(Feature.bottom);
    }
};

/// One end of a constraint: a feature of an object, or (object `.none`)
/// of the parent the other end's object sits in: the space (its origin,
/// and its boundary's edges when it has one) or the panel (its outline and
/// its object origin, in its own frame).
pub const ConstraintEnd = struct {
    object: ObjectId = .none,
    feature: Feature,
    /// With `object` a sketch view: the point of its sketch this end is
    /// (its `origin_x` or `origin_y`, as a construction line's point). It
    /// follows the sketch, and is never moved for the constraint.
    point: ?sketch_.PointRef = null,
};

/// A parametric constraint: adding it, or changing its value, moves what
/// it constrains (the object of end `a`; end `b` is the reference) to
/// exactly where it says. Both ends' features are on one axis, and their
/// objects share a parent (or `b` is that parent).
pub const Constraint = struct {
    id: ObjectId = .none,
    kind: enum {
        /// `a`'s feature and `b`'s lie `value` mm apart; 0 aligns them.
        /// Two features of one object give it a size (its right edge 40
        /// mm from its left).
        offset,
        /// `a`'s size on the axis and `b`'s differ by `value` mm; 0 makes
        /// them equal.
        equal_size,
    } = .offset,
    a: ConstraintEnd,
    b: ConstraintEnd,
    /// Never negative: a distance has no start or end (the owner,
    /// 2026-11-24). Which way it runs is `side`.
    value: f64 = 0,
    /// 1: `a`'s feature right of (or above) `b`'s, or `a` the larger; -1:
    /// the other way. Kept as it was made, whatever the value.
    side: f64 = 1,
    /// Driving: it sets where things are. Reference (false): a dimension
    /// that reports what the geometry measures, follows it, and takes no
    /// part in solving (drawn with its value in parentheses).
    driving: bool = true,
    /// Where its dimension is drawn, relative to the constrained object
    /// (end `a`), so it moves with it.
    place: ConstraintPlace = .{},
    /// Equal sizes as peers (the owner, 2026-11-24): with two or more,
    /// this `equal_size` is one constraint over the set, every member's
    /// size on the axis of `a.feature` held equal, and no member a
    /// reference: whichever member changes (dragged, a width typed) is
    /// held, and the others follow it. Its ends name no object (their
    /// features give the axis). A member removed leaves the rest equal.
    /// (A pair kept in `a` and `b`, as older files have them, holds `a`
    /// to `b`; reading a file folds those into sets: `foldEqualSets`.)
    peers: std.ArrayList(ObjectId) = .empty,
    /// A set's size as last solved, which its members shared: a member
    /// whose size now differs has been changed, and leads. Below 0 before
    /// the first solve: then the first member leads, so the first chosen
    /// sets the starting size (the owner, 2026-11-26).
    shared: f64 = -1,

    /// Whether this is a set of equal sizes (`peers`).
    pub fn isSet(c: Constraint) bool {
        return c.kind == .equal_size and c.peers.items.len > 0;
    }

    /// The objects it names: a set's members, or its ends' objects.
    pub fn objects(c: *const Constraint, buf: *[2]ObjectId) []const ObjectId {
        if (c.isSet()) return c.peers.items;
        buf[0] = c.a.object;
        if (c.b.object == .none or c.b.object == c.a.object) return buf[0..1];
        buf[1] = c.b.object;
        return buf[0..2];
    }

    /// Whether it names object `id`.
    pub fn names(c: *const Constraint, id: ObjectId) bool {
        if (id == .none) return false;
        var buf: [2]ObjectId = undefined;
        return std.mem.indexOfScalar(ObjectId, c.objects(&buf), id) != null;
    }
};

/// Where a constraint's dimension is drawn, after drafting practice
/// (`zparades_constraint.dimension.Placement`): its line `offset` mm from the
/// middle of its features (up for a horizontal dimension, left for a
/// vertical one), its value `text` mm along the line from its middle,
/// arrows outside, hidden. Saved with it; placement only: it changes
/// nothing the constraint holds. (An older file's `across` and `along`
/// are not read: its dimensions come back on their features.)
pub const ConstraintPlace = @import("zparades_constraint").dimension.Placement;

/// A named pen: what a stroke is drawn with (colour, width, caps, joins).
/// Ink that takes it follows when it changes.
pub const StrokeStyle = struct {
    id: ObjectId = .none,
    stroke: figure_.Stroke,
    /// The document colour its colour is (`DocColour`), kept in its
    /// stroke's colour; `.none`: the stroke's own value.
    colour: ObjectId = .none,

    pub const named_on_core = true;
};

/// A named colour of the document (blueprint "Named colours for ink and
/// fills", the owner, 2026-11-29): pens and fill styles name one by its
/// ID, and take its value. Taken from a colour catalogue (a sheet with a
/// colour column: the built-in CSS named colours, or one of the user's),
/// it stays linked to that row: found by name once, then held by the
/// sheet's ID and the row's name (a read-only catalogue's rows never
/// rename). A linked colour's value is the row's; it is changed only once
/// detached.
pub const DocColour = struct {
    id: ObjectId = .none,
    /// Additive (sRGB) as a CSS name is in design; subtractive (Lab)
    /// colours come with the manufacturing view.
    value: colour_.Value,
    /// The catalogue sheet it is linked to; `.none`: its own value.
    sheet: ObjectId = .none,
    /// The catalogue row it is linked to, by its name.
    row: []const u8 = "",

    pub fn linked(c: DocColour) bool {
        return c.sheet != .none;
    }

    pub const named_on_core = true;
};

/// What a connection's end is drawn with.
pub const ConnectorEnd = enum { none, arrow, dot, bar };

/// How connections (`sketch_.connector`) look: their path's stroke and
/// what marks each end. A connection names one by its ID.
pub const ConnectorStyle = struct {
    id: ObjectId = .none,
    /// Its path's stroke style. With one, its connections are
    /// manufactured: drawn in the sketch's figure, so in panels and
    /// output. With none, they are annotation: seen only as the sketch's
    /// construction (the owner, 2026-11-25).
    stroke: ObjectId = .none,
    /// At the attachment point, and at the end.
    start: ConnectorEnd = .arrow,
    end: ConnectorEnd = .none,
    /// The marks' length (an arrow's), mm.
    size: f64 = 1.2,
    /// A Dubins path's bend radius and straight leads, mm: where a new
    /// connection starts; each may then change its own.
    radius: f64 = 2,
    lead: f64 = 1,

    pub const named_on_core = true;
};

/// A named fill: a colour in a pattern (solid, or a hatch). `cutout`
/// says what it means for manufacture: the area is cut out.
pub const FillStyle = struct {
    id: ObjectId = .none,
    color: art_.Color,
    pattern: figure_.Pattern,
    cutout: bool = false,
    /// The document colour its colour is (`DocColour`), kept in `color`;
    /// `.none`: `color`'s own value.
    colour: ObjectId = .none,
    /// On a piece: its colour from the prototype's colour slot of this
    /// name (plan 3, the owner 2026-12-05), each piece's from its sheet
    /// row; empty, or anywhere else: its own.
    slot: []const u8 = "",
    /// What a manufacturing plan makes where it fills, by finish name
    /// (the owner, 2026-12-09: a board's mask-free areas): on a PCB
    /// "exposed copper (ENIG)", "bare FR-4", "copper under mask" or
    /// "silkscreen". Empty: as the stack layer taking it says. Its fills
    /// on a panel are art of their own, named after the style.
    finish: []const u8 = "",

    pub const named_on_core = true;
};

/// A prototype's colour slot (plan 3, the owner 2026-12-05): a name
/// fills and tracks take their colour from, its default colour; a build
/// sheet's colour column of that name sets each piece's.
pub const ColourSlot = struct {
    name: []const u8,
    color: art_.Color = .{ .r = 0, .g = 0, .b = 0 },
};

/// A paragraph style's ID: its own object ID.
pub const ParaId = ObjectId;

/// What a paragraph is, semantically: body text or a heading of a level.
/// A paragraph is each stretch of text that wraps as one; its kind says
/// what it is, its style (or its flow style's assignment for the kind)
/// how it looks.
pub const ParaKind = enum {
    body,
    heading_1,
    heading_2,
    heading_3,

    pub fn isHeading(k: ParaKind) bool {
        return k != .body;
    }
};

/// What a paragraph separator starts: the next paragraph's own style
/// (null: its flow's, or its flow style's assignment for its kind) and
/// its kind.
pub const ParaBreak = struct {
    style: ?ParaId = null,
    kind: ParaKind = .body,
};

pub const Sides = struct {
    left: f64 = 0,
    right: f64 = 0,
    top: f64 = 0,
    bottom: f64 = 0,

    pub fn all(v: f64) Sides {
        return .{ .left = v, .right = v, .top = v, .bottom = v };
    }

    pub fn inset(s: Sides, b: geom.Box) geom.Box {
        return .{ .x0 = b.x0 + s.left, .y0 = b.y0 + s.bottom, .x1 = b.x1 - s.right, .y1 = b.y1 - s.top };
    }
};

pub const Align = enum { start, centre, end };

/// How a paragraph's lines sit in their segments: as `Align`, or
/// justified (spaces between words stretched to fill each line but its
/// last).
pub const ParagraphAlign = enum { start, centre, end, justify };

/// Named paragraph settings, which a paragraph of a flow takes by its
/// separator. Lengths in mm: indents from a segment's start and end, the
/// first line's further indent (negative for a hanging one), space before
/// and after the paragraph and between its lines, added to where its
/// segments go along the track's path.
/// See `ParagraphStyle.tall`.
pub const TallContent = enum { around, move, fixed };

/// How far a paragraph rule runs along its line: the whole segment (the
/// column), between the paragraph's indents, or under the line's text.
pub const RuleLength = enum { column, indents, text };

/// A rule drawn above a paragraph (over its first line) or below it
/// (under its last), as FrameMaker's frames above and below: a line
/// drawn with a pen (a stroke style: colour, width, caps, dashes; ink
/// that takes it follows when it changes). Sizes keep the units typed.
pub const ParagraphRule = struct {
    /// Its pen; none: no rule.
    pen: ObjectId = .none,
    /// Its weight, as typed (relative forms to the pen's width); null:
    /// the pen's own width.
    weight: ?units_.Quantity = null,
    /// The gap between the rule's middle and its line's band (above the
    /// first line's top, below the last line's bottom), as typed; relative
    /// forms to the line pitch.
    offset: units_.Quantity = .{ .value = 2, .unit = .pt },
    length: RuleLength = .indents,

    pub fn on(r: ParagraphRule) bool {
        return r.pen != .none;
    }
};

/// A sort: one unit typed into a flow and taken out of it whole, as a
/// piece of hand-set type was (Travis, 2026-11-24). Sorts are kept in
/// cases, a keyboard's worth each (see `Case`).
pub const Sort = union(enum) {
    /// Text, set as typed (a glyph, usually).
    text: []const u8,
    /// A tile of `prototype` (null: the track's own), as long along its
    /// track as `size`.
    tile: struct { prototype: ?PrototypeId = null, size: SortSize, id: []const u8 = "" },
    /// A blank (space between tiles), as long as `size`.
    blank: struct { size: SortSize, id: []const u8 = "" },

    /// The short id a key shows for the sort (Travis, 2026-11-24): its own
    /// `id` when it has one; else text as it is, a tile by its length
    /// (`length`, resolved where it is put: 1¼), a blank by its length after
    /// a ␣ (␣½). Written into `buf` when made.
    pub fn shortId(s: Sort, buf: []u8, length: ?f64) []const u8 {
        switch (s) {
            .text => |t| return t,
            .tile => |t| if (t.id.len > 0) return t.id,
            .blank => |b| if (b.id.len > 0) return b.id,
        }
        const mark: []const u8 = if (s == .blank) "␣" else "";
        const v = length orelse return if (s == .blank) "␣" else "▭";
        const whole = @floor(v + 1e-9);
        const frac = v - whole;
        const fracs = [_]struct { f64, []const u8 }{ .{ 0.25, "¼" }, .{ 0.5, "½" }, .{ 0.75, "¾" }, .{ 1.0 / 3.0, "⅓" }, .{ 2.0 / 3.0, "⅔" }, .{ 0.125, "⅛" } };
        if (frac < 1e-6) return std.fmt.bufPrint(buf, "{s}{d}", .{ mark, whole }) catch mark;
        for (fracs) |f| if (@abs(frac - f[0]) < 1e-6) {
            return if (whole == 0)
                std.fmt.bufPrint(buf, "{s}{s}", .{ mark, f[1] }) catch mark
            else
                std.fmt.bufPrint(buf, "{s}{d}{s}", .{ mark, whole, f[1] }) catch mark;
        };
        var t = std.fmt.bufPrint(buf, "{s}{d:.2}", .{ mark, v }) catch return mark;
        while (t[t.len - 1] == '0') t = t[0 .. t.len - 1];
        return t;
    }
};

/// A sort's length along its track: `units` of its prototype's unit, or
/// the `step`th length its prototype offers (0: the first; for a blank,
/// `step` + 1 of the prototype's steps), so one case serves every track.
pub const SortSize = union(enum) {
    units: f64,
    step: u8,
};

/// One key of a case: which key (`graven_keys`: by its position, the same
/// key whatever the layout, or by the symbol it types, wherever the layout
/// puts it), its sort, and the sort its upper case (Shift or Caps Lock)
/// types.
pub const CaseKey = struct {
    key: keyboard.Key,
    lower: ?Sort = null,
    upper: ?Sort = null,
};

/// A case: sorts on the keys of the keyboard, chosen while typing in a
/// flow so the keys type them. A document keeps its own; Graven has
/// `builtin_cases`.
pub const Case = struct {
    id: ObjectId = .none,
    /// Its name, a field of its own (not on core): Graven's own cases
    /// (`builtin_cases`) are constants with no core ID.
    name: []const u8 = "",
    keys: []const CaseKey = &.{},

    /// The sort typed text `txt` stands for in this case, on keyboard
    /// layout `on`: the key that types it there, its lower sort, or its
    /// upper one where typing `txt` took Shift (or Caps Lock).
    pub fn sortFor(c: Case, on: *const keyboard.Layout, txt: []const u8) ?Sort {
        const at = on.find(txt) orelse return null;
        for (c.keys) |k| if (k.key.on(on)) |p| if (p.eql(at.pos)) return if (at.shift) k.upper else k.lower;
        return null;
    }
};

/// Graven's own cases. Tiles: the digit row's keys (E01 to E10, which type
/// digits unshifted on most layouts, shifted on French) type the track's
/// tiles, its first ten lengths; with Shift, blanks of one to ten steps
/// (the keyboard tile entry of before, 2026-11-18). Greek: on the keys
/// that type the Latin letters, wherever the layout has them.
pub const builtin_cases = [_]Case{
    .{ .name = "Tiles", .keys = &tiles_keys },
    .{ .name = "Greek", .keys = &greek_keys },
};

/// Greek on the Latin letters as RFC 1345 pairs them (a α, h θ, c ξ, q ψ,
/// w ω …); Shift gives the capital.
const greek_keys = blk: {
    const pairs = [_]struct { u8, []const u8, []const u8 }{
        .{ 'a', "α", "Α" },
        .{ 'b', "β", "Β" },
        .{ 'g', "γ", "Γ" },
        .{ 'd', "δ", "Δ" },
        .{ 'e', "ε", "Ε" },
        .{ 'z', "ζ", "Ζ" },
        .{ 'y', "η", "Η" },
        .{ 'h', "θ", "Θ" },
        .{ 'i', "ι", "Ι" },
        .{ 'k', "κ", "Κ" },
        .{ 'l', "λ", "Λ" },
        .{ 'm', "μ", "Μ" },
        .{ 'n', "ν", "Ν" },
        .{ 'c', "ξ", "Ξ" },
        .{ 'o', "ο", "Ο" },
        .{ 'p', "π", "Π" },
        .{ 'r', "ρ", "Ρ" },
        .{ 's', "σ", "Σ" },
        .{ 't', "τ", "Τ" },
        .{ 'u', "υ", "Υ" },
        .{ 'f', "φ", "Φ" },
        .{ 'x', "χ", "Χ" },
        .{ 'q', "ψ", "Ψ" },
        .{ 'w', "ω", "Ω" },
        .{ 'j', "ς", "ϑ" },
        .{ 'v', "ϕ", "ϖ" },
    };
    var ks: [pairs.len]CaseKey = undefined;
    for (pairs, 0..) |p, i| ks[i] = .{ .key = .{ .sym = &.{p[0]} }, .lower = .{ .text = p[1] }, .upper = .{ .text = p[2] } };
    break :blk ks;
};

const tiles_keys = blk: {
    var ks: [10]CaseKey = undefined;
    for (0..10) |i| ks[i] = .{
        .key = .{ .pos = .{ .row = .E, .col = @intCast(i + 1) } },
        .lower = .{ .tile = .{ .size = .{ .step = i } } },
        .upper = .{ .blank = .{ .size = .{ .step = i } } },
    };
    break :blk ks;
};

pub const ParagraphStyle = struct {
    id: ObjectId = .none,
    alignment: ParagraphAlign = .start,
    indent_start: f64 = 0,
    indent_end: f64 = 0,
    first: f64 = 0,
    space_before: f64 = 0,
    space_after: f64 = 0,
    line_gap: f64 = 0,
    /// What a line does about something it holds that reaches past its
    /// font's own ascender or descender (a display-style formula): the
    /// lines above and below break around it (the owner, 2026-11-23), it
    /// moves down to clear the line above (the lines after it follow), or
    /// the spacing is fixed (FrameMaker's Fixed) and they may overlap.
    tall: TallContent = .around,
    /// The style a new paragraph takes when Enter ends one in this style
    /// (FrameMaker's Next ¶ Tag); null: this one.
    next: ?ParaId = null,
    /// Rules over its first line and under its last (none by default).
    rule_above: ParagraphRule = .{},
    rule_below: ParagraphRule = .{},

    pub const named_on_core = true;
};

/// Where a track lies on a tile's face.
pub const FacePlace = struct {
    /// The track's box: the face less this inset, mm.
    inset: Sides = .{},
};

/// A track every tile of a prototype has: where it lies on the face, which
/// way it runs, and the style of its text. Its shape is the prototype's;
/// what is in it is each tile's own (see `TileFlow`), matched by the
/// track's ID. A row track sets its text in lines across the face; a
/// column track sets it a character at a time down the face, upright,
/// going on into the next column (neither turns text).
pub const TileTrack = struct {
    id: ObjectId = .none,
    name: []const u8,
    /// Its box on the face.
    place: FacePlace = .{},
    major: Major = .row,
    style: StyleId = .none,
    /// How each line (row) or column is set along: from its start, about
    /// its centre, or back from its end.
    alignment: Align = .start,
    /// Its text's colour (plan 3, the owner 2026-12-05): from the
    /// prototype's colour slot of this name, else `colour`, else the ink.
    colour_slot: []const u8 = "",
    colour: ?art_.Color = null,
    /// A cell of one of the prototype's tables (plan 4): its box is the
    /// table's cell, not `place`.
    cell: ?TableCell = null,
    /// Text every piece shows here (a table's row label): set, no build
    /// sheet column fills it.
    text: []const u8 = "",
    /// Its text from a sheet by the tile's sequence number (`Model.tileSequence`):
    /// null for none.
    sequence: ?SequenceCell = null,
};

/// Where a prototype track takes its text by its tile's sequence number
/// (the owner, 2026-12-12): tiles placed in a track or a grid are numbered
/// from 1 by their place in it (not a property of the tile), so tile `n`
/// reads the cell `n - 1` cells on from `row`, `col` (the cell for tile 1,
/// A1 = 0, 0) in the direction `advance`. No column of cell addresses is
/// needed in the sheet.
pub const SequenceCell = struct {
    sheet: ObjectId = .none,
    row: u32 = 0,
    col: u32 = 0,
    advance: Advance = .down,

    pub const Advance = enum { down, right };

    /// The grid cell tile number `n` (from 1) reads.
    pub fn cellFor(sc: SequenceCell, n: u32) struct { row: u32, col: u32 } {
        const k = n -| 1;
        return switch (sc.advance) {
            .down => .{ .row = sc.row + k, .col = sc.col },
            .right => .{ .row = sc.row, .col = sc.col + k },
        };
    }
};

/// Where a track lies in a table: the table's ID, its row and column.
pub const TableCell = struct { table: ObjectId, row: u32, col: u32 };

/// A table's column (plan 4, the owner 2026-12-05): `width` mm when it is
/// above 0, else a `share` of the width the fixed columns leave.
pub const TableColumn = struct { width: f64 = 0, share: f64 = 1 };

/// Which rules a table draws, in its pen.
pub const TableRules = struct {
    frame: bool = false,
    /// Under its first row.
    header: bool = true,
    /// Between its rows (other than under the header).
    rows: bool = false,
    columns: bool = false,
};

/// A table on a prototype's face (plan 4, the owner 2026-12-05: tables
/// whose cells reflect sheet cells; they go anywhere a track goes): a
/// grid of cells in a box, each cell one of the prototype's tracks
/// (`TileTrack.cell`), so a build sheet's column of a cell's name fills
/// it on each piece, and its text wraps, takes a style, alignment and
/// colour as any track's does.
pub const TileTable = struct {
    id: ObjectId = .none,
    name: []const u8,
    /// Its box: the face less this inset.
    place: FacePlace = .{},
    columns: []const TableColumn = &.{},
    /// Each row's height, mm; 0: as tall as its tallest cell needs.
    rows: []const f64 = &.{},
    /// Its rules' pen (a stroke style); none: no rules.
    pen: ObjectId = .none,
    rules: TableRules = .{},
    /// Between a cell's edge and its text, mm.
    padding: f64 = 0.8,
};

/// The cells of a sheet a canvas table mirrors (plan 4): visible columns
/// (0 is the rows' names, then the sheet's columns) and rows from the
/// first, `cols` and `rows` of them (0: all the rest, so the table grows
/// and shrinks with the sheet).
pub const SheetRange = struct {
    sheet: ObjectId = .none,
    first_row: u32 = 0,
    first_col: u32 = 0,
    rows: u32 = 0,
    cols: u32 = 0,
    /// A header row from the columns' names.
    header: bool = true,
};

/// A table set straight on a canvas, page or panel (plan 4): a box at
/// `origin` (its top-left corner, mm in the parent's frame) `width` wide,
/// as tall as its rows, its cells a sheet range's.
pub const CanvasTable = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    width: f64 = 100,
    /// Columns (missing ones share what is left), each row's height (0 or
    /// missing: as tall as its text), rules, pen and padding.
    table: TileTable,
    source: SheetRange = .{},
    style: StyleId = .none,
    /// The header row's style; none: the table's.
    header_style: StyleId = .none,
    /// Its columns' alignments in turn; missing: the first start, the
    /// rest end.
    alignments: []const Align = &.{},


        pub const named_on_core = true;
    /// The sheet columns and rows it shows, clipped to the sheet.
    pub fn span(t: CanvasTable, sh: *const LegendSheet) struct { col0: usize, cols: usize, row0: usize, rows: usize } {
        const all_cols = sh.columnCount() + 1;
        const col0 = @min(t.source.first_col, all_cols);
        const cols = if (t.source.cols == 0) all_cols - col0 else @min(t.source.cols, all_cols - col0);
        const all_rows = sh.dataRows().len;
        const row0 = @min(t.source.first_row, all_rows);
        const rows = if (t.source.rows == 0) all_rows - row0 else @min(t.source.rows, all_rows - row0);
        return .{ .col0 = col0, .cols = cols, .row0 = row0, .rows = rows };
    }

    /// Its position is on core (`logic.places`, `Model.posOf`).
    pub const placed_on_core = true;
};

/// A tile's content in one of its prototype's tracks: runs of text and
/// equations, and hard breaks (no tiles). It has an ID of its own, so the
/// tile's track can be connected to by ID.
/// Named by its tile and track, with no ID of its own: a slot a sheet
/// drives is dropped when emptied and made again, the same content.
pub const TileFlow = struct {
    /// The prototype track it fills.
    track: ObjectId,
    items: std.ArrayList(Item) = .empty,
};

/// Which ways tiles of a prototype may grow from 1u × 1u: wider along their
/// track, taller across tracks (spanning them), both or neither.
pub const Expand = struct {
    horizontal: bool = true,
    vertical: bool = true,
};

/// A kind of tile (a keyboard key, a calculator key): what every tile made
/// from it shares. Tiles refer to their prototype, never copy it, so a
/// change to it changes them all.
pub const TilePrototype = struct {
    id: ObjectId = .none,
    /// A tile's body: its pitch box less this inset, mm.
    body_inset: Sides = .{},
    /// Its labelling face: the body less this inset, mm.
    face_inset: Sides = .{},
    /// The tracks on the face, in order (see `TileTrack`).
    tracks: []const TileTrack = &.{},
    /// Which ways its tiles may grow from 1u × 1u.
    expand: Expand = .{},
    /// The widths and heights its tiles may take where they may grow, u;
    /// empty allows any.
    widths: []const f64 = &.{},
    heights: []const f64 = &.{},
    /// How its tiles look, drawn for 1u × 1u and stretched; null for a flat
    /// body and face drawn from the insets.
    art: ?art_.Art = null,
    /// Its unit, mm per u (19.05 for PC keys): tile sizes are in it, so a
    /// tile keeps its size in any track, a text track included. Null takes
    /// the pitch of the track it is in.
    unit: ?f64 = null,
    /// Its tiles are spacers: no art and no labels, shown faintly while
    /// editing and left out of output (the built-in Blank prototype).
    spacer: bool = false,
    /// A sketch its tiles are drawn from, in place of `art`.
    sketch: ?PrototypeSketch = null,
    /// Its colour slots (`ColourSlot`).
    colours: []const ColourSlot = &.{},
    /// Its tables (`TileTable`).
    tables: []const TileTable = &.{},
    /// Its back face (plan 5, the owner 2026-12-05): a prototype of its
    /// own (its sketch, art and tracks) drawn on the piece's reverse, its
    /// tracks filled from the piece's build sheet row as the front's are.
    back: PrototypeId = .none,
    /// For a back face: the prototype it is the back of.
    back_of: PrototypeId = .none,
    /// The 3D references its tiles carry, by tile size (see `TileSolid`).
    solids: []const TileSolid = &.{},
    /// Its tiles are placed on a panel by themselves (panel tiles, the
    /// owner 2026-12-09): see `OnPanel`. Null for any other prototype.
    on_panel: ?OnPanel = null,
    /// Its tiles' height in 3D views where they carry no 3D reference, mm:
    /// each tile's outline extruded that far up from its panel, its text on
    /// top (the owner, 2026-12-03). Null: drawn flat on the panel.
    depth: ?f64 = null,
    /// What happens to one of its tiles that lands at the start of a
    /// segment after a soft break: kept (blanks, like a keyboard's gaps), or
    /// dropped (a space between words).
    at_soft_break: enum { keep, drop } = .keep,
    /// Its tiles are letters (an illuminated initial, a symbol in a
    /// legend): one binds to the item after it when that is not a break,
    /// space or blank, so it stays with the rest of its word.
    letter: bool = false,
    /// Where its tiles' baseline lies, u above their bottom edge: in a row
    /// a tile is then set on the row's text baseline, and what reaches
    /// below the row (a drop cap) closes that stretch of the rows after.
    /// Null sets tiles from the row's top.
    baseline: ?f64 = null,

    /// The 3D reference its tiles of size `w` × `h` u carry, if any.
    pub fn solidFor(p: TilePrototype, w: f64, h: f64) ?TileSolid {
        for (p.solids) |so| if (@abs(so.w - w) < 1e-6 and @abs(so.h - h) < 1e-6 and so.reference != .none) return so;
        return null;
    }

    /// mm per u for its tiles in a track of pitch `track_pitch`.
    pub fn unitIn(p: TilePrototype, track_pitch: f64) f64 {
        return p.unit orelse track_pitch;
    }

    /// The size of tiles along `major`'s tracks (`.along`) or across them:
    /// widths for rows, heights for columns, and the reverse across.
    fn sizesFor(p: TilePrototype, major: Major, axis: Axis) struct { grows: bool, sizes: []const f64 } {
        const horizontal = (major == .row) == (axis == .along);
        return if (horizontal) .{ .grows = p.expand.horizontal, .sizes = p.widths } else .{ .grows = p.expand.vertical, .sizes = p.heights };
    }

    /// The smallest size its tiles take along or across `major`'s tracks, u.
    pub fn smallest(p: TilePrototype, major: Major, axis: Axis) f64 {
        const s = p.sizesFor(major, axis);
        if (!s.grows or s.sizes.len == 0) return 1;
        return std.mem.min(f64, s.sizes);
    }

    /// The finest step between the sizes its tiles take along or across
    /// `major`'s tracks, u: the largest step every allowed size is a whole
    /// multiple of (to 0.01 u). 1 where they do not grow; 0.25 where any
    /// size is allowed.
    pub fn step(p: TilePrototype, major: Major, axis: Axis) f64 {
        const s = p.sizesFor(major, axis);
        if (!s.grows) return 1;
        if (s.sizes.len == 0) return 0.25;
        var g: u64 = 0;
        for (s.sizes) |v| g = std.math.gcd(g, @as(u64, @intFromFloat(@round(v * 100))));
        return if (g == 0) 1 else @as(f64, @floatFromInt(g)) / 100;
    }

    /// Whether a tile `w` × `h` u keeps to the prototype's sizing rules. A
    /// tile that does not is flagged, not refused.
    pub fn allows(p: TilePrototype, w: f64, h: f64) bool {
        return fits(w, p.expand.horizontal, p.widths) and fits(h, p.expand.vertical, p.heights);
    }

    fn fits(size: f64, grows: bool, sizes: []const f64) bool {
        const tol = 1e-9;
        if (!grows) return @abs(size - 1) <= tol;
        if (sizes.len == 0) return true;
        for (sizes) |s| if (@abs(size - s) <= tol) return true;
        return false;
    }

    pub const named_on_core = true;
};

pub const Tile = struct {
    id: ObjectId = .none,
    /// The visible name, unique within its panel (K23, ENTER).
    designator: []const u8,
    /// Width and height in pitch units of its region.
    w: f64 = 1,
    h: f64 = 1,
    /// The kind of tile it is.
    /// `.none` takes the document's first prototype (see `addTile`).
    prototype: PrototypeId = .none,
    removed: bool = false,
    /// Its own values for its prototype's sketch parameters (a homing bump
    /// switched on); the sketch's own expressions give the rest.
    params: std.ArrayList(TileParam) = .empty,
    /// Its content in its prototype's tracks.
    flows: std.ArrayList(TileFlow) = .empty,
    /// The build sheet row it was made from, if a build sheet made it
    /// (see `SheetBuild`): kept in step with that row by `syncBuildSheets`.
    made: ?TileMade = null,
};

/// Where a tile a build sheet made comes from: the sheet, its row (by the
/// row's ID) and which of that row's copies it is, from 0.
pub const TileMade = struct {
    sheet: ObjectId,
    row: ObjectId,
    copy: u32 = 0,
};

// The sheet's data (`graven_sheet`, lib/sheet/model.zig), named here as before.
const sheet_model_ = @import("graven_sheet").model;
pub const sheet_block_ = @import("graven_sheet").block;

/// While set (`History.doIn`), `applySheetBlock` leaves here the edits
/// undoing its block, made in the model's arena: inverse undo
/// (`History.undo`). `whole` is false when the block held edits the
/// document did itself (a row's name, a column from slots), which have
/// no inverse yet.
pub var sheet_undo: ?*SheetUndoSink = null;
pub const SheetUndoSink = struct {
    sheet: ObjectId = .none,
    edits: []const sheet_block_.Edit = &.{},
    whole: bool = true,
};
const sheet_edit_ = @import("graven_sheet").edit;
pub const sheet_style = @import("graven_sheet").style;
pub const SheetBuild = sheet_model_.SheetBuild;
pub const LegendSheet = sheet_model_.LegendSheet;
pub const CellMerge = sheet_model_.CellMerge;
pub const ColumnKind = sheet_model_.ColumnKind;
pub const RefKind = sheet_model_.RefKind;
pub const CellLink = sheet_model_.CellLink;
pub const ColumnMeasure = sheet_model_.ColumnMeasure;
pub const titleWithUnit = sheet_model_.titleWithUnit;
pub const unitTitled = sheet_model_.unitTitled;
pub const SheetRow = sheet_model_.SheetRow;
pub const SheetStyle = sheet_model_.Style;

pub const TileParam = struct { name: []const u8, value: f64 };

/// A library object's parameter taking its value from a sheet's cell (the
/// owner, 2026-11-28: a hole's diameter from a fastener sheet's row). The
/// sheet is held by ID; its row and column by name, found once and kept
/// in step when either is renamed. A parameter is not a constraint: the
/// cell's value is applied when the link is made and whenever the cell's
/// value changes, and between, the object stays free (drag it, and the
/// link says it differs, `paramLinkState`).
pub const ParamLink = struct {
    id: ObjectId = .none,
    /// The sketch (`SketchItem.id`), the object in it and its parameter.
    sketch: ObjectId,
    object: u32,
    param: u32,
    sheet: ObjectId,
    row: []const u8,
    column: []const u8,
    /// The value last applied, base units; null until one is.
    applied: ?f64 = null,
};

/// A property holding an expression (Mnemopyx, 2026-12-13, the FreeCAD
/// way: sheets live in projects; parts reach them through bindings, by
/// ID). The expression is a formula as a cell holds one: its text as
/// typed (`=Dims.B2 * 2`, `=Mine.M3.Pitch`), kept as zliveval bytecode
/// with references by sheet, row and column IDs, so renames and moves
/// never break it. Evaluated with the document's sheets and the
/// project's workbooks (`Model.workbooks`); its value applied to the
/// property whenever it changes. Stage 1: library objects' parameters.
pub const Binding = struct {
    id: ObjectId = .none,
    target: BindTarget,
    formula: sheet_model_.Formula = .{},
    /// The value last applied, base units; null until one is.
    applied: ?f64 = null,
};

/// A part making pieces from a sheet's rows (a build sheet held in the
/// part, Mnemopyx 2026-12-13: sheets live in projects): the sheet (the
/// part's own ID, or a workbook's by its own ID) and what it makes.
pub const Generator = struct {
    id: ObjectId = .none,
    sheet: ObjectId,
    build: sheet_model_.SheetBuild,
};

/// What a binding sets.
pub const BindTarget = union(enum) {
    /// A library object's parameter: the sketch (`SketchItem.id`), the
    /// object in it, the parameter's ID.
    param: struct { sketch: ObjectId, object: u32, param: u32 },
    /// A tile prototype's track (a slot), for every tile made from it:
    /// evaluated per tile, `n` its sequence number (`Model.tileSequence`),
    /// so `=INDEX(Labels.B:B, n + 1)` gives tile n the cell n rows down.
    slot: struct { prototype: ObjectId, track: ObjectId },
    /// A track's text (a caption's base: its uses follow it), by the
    /// track's ID.
    track: ObjectId,
    /// A dial's labels (`SketchDial`): evaluated per label, `n` its
    /// number from 1 round the dial.
    dial: struct { sketch: ObjectId, object: u32 },
    /// One tile's slot (a legend sheet's cell for that key), over its
    /// prototype's (`slot`).
    tile_slot: struct { tile: TileId, track: ObjectId },

    pub fn eql(a: BindTarget, b: BindTarget) bool {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        return switch (a) {
            .track => |x| x == b.track,
            .tile_slot => |x| x.tile == b.tile_slot.tile and x.track == b.tile_slot.track,
            .dial => |x| x.sketch == b.dial.sketch and x.object == b.dial.object,
            .param => |x| switch (b) {
                .param => |y| x.sketch == y.sketch and x.object == y.object and x.param == y.param,
                else => false,
            },
            .slot => |x| switch (b) {
                .slot => |y| x.prototype == y.prototype and x.track == y.track,
                else => false,
            },
        };
    }
};

/// How a parameter link stands (`Model.paramLinkState`).
pub const ParamLinkState = enum {
    /// The parameter measures the cell's value.
    holds,
    /// The geometry has moved off it since (dragged, or the shape refused).
    differs,
    /// Its sheet, row or column is gone, or the cell is not a value.
    no_value,
};

/// A tile prototype's own copy of a sketch (see `Model.applySketch`): how its
/// tiles are drawn, solved again for each tile's size.
/// The image a tile's picture shows, by the picture's name (`Sketch.picture_links`):
/// from the tile's sheet row, else the picture's own.
pub const PictureImage = struct {
    name: []const u8,
    image: ObjectId,
    /// Its width over its height.
    aspect: f64,
    tint: art_.Color = .{ .r = 160, .g = 160, .b = 150 },
};

/// A colour slot's colour on one piece (`Model.tileColours`).
pub const SlotColour = struct { name: []const u8, color: art_.Color };

pub const PrototypeSketch = struct {
    /// The copy's own ID.
    id: ObjectId,
    /// The sketch it was copied from.
    from: ObjectId,
    sketch: sketch_.Sketch,
    /// The parameters that take a tile's horizontal and vertical size, mm;
    /// empty for none: the sketch has one size (external geometry from a
    /// 3D reference, say).
    width_param: []const u8,
    height_param: []const u8,
    /// Where the sketch's origin sits from the tile's origin (its pitch
    /// box's bottom-left corner, or its centre when `centred`), mm.
    offset: geom.Point = .{ .x = 0, .y = 0 },
    centred: bool = false,
    /// The source's version, when it is drawn from a sketch live (a grid
    /// stamp's): a change to it solves its instances again.
    version: u32 = 0,
};

/// A run of label markup in a track's flow: words, an equation, or both
/// (equations are markup too). For now a run is one unbreakable item, set
/// as a single line in its style; breaking between its words comes later.
/// A flow's markup language (LaTeX, Markdown, Typst).
pub const Markup = edit_.Markup;

pub const Run = struct {
    style: StyleId = .none,
    content: []const u8,
    /// An equation, built in equation mode: its own item, which text typed
    /// in the flow beside it does not join, and which no run is joined to.
    equation: bool = false,
    /// In a Native flow: what its text is (emphasis, strong …), as data
    /// rather than markup (Mnemopyx, 2026-12-15). Other flows' runs say it
    /// in their markup and leave this empty.
    marks: glyphic.Marks = .{},
};

/// A table in a flow (Mnemopyx, 2026-12-17: flows hold in-line tables,
/// as Markdown does): a paragraph of its own, set across the track
/// between the paragraphs before and after it, its cells short texts in
/// the flow's entry style, row by row.
pub const FlowTable = struct {
    /// Columns a row.
    cols: u32 = 1,
    /// Each cell's markup, row by row (`cols` to a row; a short last row
    /// is filled out with empty cells).
    cells: []const []const u8 = &.{},
    /// Its first row is a header: set in the header style, a rule under it.
    header: bool = true,
    /// Its cells' text style (none: the run style before it), and its
    /// header's (none: the cells' style, bold where the face has it).
    style: StyleId = .none,
    header_style: StyleId = .none,
    /// Column widths (missing ones share what is left), rules, their pen
    /// (none: a hairline in the ink) and the padding round each cell's text.
    columns: []const TableColumn = &.{},
    rules: TableRules = .{ .frame = true, .header = true, .rows = true, .columns = true },
    pen: ObjectId = .none,
    padding: f64 = 1,
    /// Its columns' alignments in turn; missing: start.
    alignments: []const Align = &.{},

    pub fn rows(t: FlowTable) usize {
        if (t.cols == 0) return 0;
        return (t.cells.len + t.cols - 1) / t.cols;
    }

    /// Cell (`row`, `col`)'s markup (empty past the cells).
    pub fn cell(t: FlowTable, row: usize, col: usize) []const u8 {
        const k = row * t.cols + col;
        return if (col < t.cols and k < t.cells.len) t.cells[k] else "";
    }

    /// A copy owning its cells, columns and alignments (allocated with `al`).
    pub fn dupe(t: FlowTable, al: Allocator) Allocator.Error!FlowTable {
        var out = t;
        const cells = try al.alloc([]const u8, t.cells.len);
        for (cells, t.cells) |*d, c| d.* = try al.dupe(u8, c);
        out.cells = cells;
        out.columns = try al.dupe(TableColumn, t.columns);
        out.alignments = try al.dupe(Align, t.alignments);
        return out;
    }

    /// What it shows and how, into hash `h`.
    pub fn hash(t: FlowTable, h: *std.hash.Wyhash) void {
        h.update(std.mem.asBytes(&t.cols));
        for (t.cells) |c| {
            h.update(std.mem.asBytes(&c.len));
            h.update(c);
        }
        h.update(std.mem.asBytes(&t.header));
        h.update(std.mem.asBytes(&t.style));
        h.update(std.mem.asBytes(&t.header_style));
        h.update(std.mem.sliceAsBytes(t.columns));
        h.update(std.mem.asBytes(&t.rules));
        h.update(std.mem.asBytes(&t.pen));
        h.update(std.mem.asBytes(&t.padding));
        h.update(std.mem.sliceAsBytes(t.alignments));
    }

    /// Whether `line` is a row of a Markdown pipe table (it starts with
    /// `|`, spaces before it aside).
    pub fn isPipeRow(line: []const u8) bool {
        const t = std.mem.trim(u8, line, " \t\r");
        return t.len >= 2 and t[0] == '|';
    }

    /// The cells of pipe-table row `line`, trimmed, `\|` read as `|`
    /// (allocated with `al`).
    fn pipeCells(al: Allocator, line: []const u8) Allocator.Error![]const []const u8 {
        var t = std.mem.trim(u8, line, " \t\r");
        if (t.len > 0 and t[0] == '|') t = t[1..];
        if (t.len > 0 and t[t.len - 1] == '|' and !(t.len > 1 and t[t.len - 2] == '\\')) t = t[0 .. t.len - 1];
        var cells: std.ArrayList([]const u8) = .empty;
        var cur: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        while (i < t.len) : (i += 1) {
            if (t[i] == '\\' and i + 1 < t.len and t[i + 1] == '|') {
                try cur.append(al, '|');
                i += 1;
            } else if (t[i] == '|') {
                try cells.append(al, std.mem.trim(u8, cur.items, " \t"));
                cur = .empty;
            } else try cur.append(al, t[i]);
        }
        try cells.append(al, std.mem.trim(u8, cur.items, " \t"));
        return cells.items;
    }

    /// The column alignments of delimiter row `line` (`---`, `:--`,
    /// `:-:`, `--:`), or null if it is not one.
    fn delimiterRow(al: Allocator, line: []const u8) Allocator.Error!?[]const Align {
        const cells = try pipeCells(al, line);
        const out = try al.alloc(Align, cells.len);
        for (cells, out) |c, *o| {
            if (c.len == 0) return null;
            const l = c[0] == ':';
            const r = c[c.len - 1] == ':';
            const dashes = c[@intFromBool(l) .. c.len - @intFromBool(r and c.len > 1)];
            if (dashes.len == 0) return null;
            for (dashes) |ch| if (ch != '-') return null;
            o.* = if (l and r) .centre else if (r) .end else .start;
        }
        return out;
    }

    /// A table from Markdown pipe-table rows `lines` (GFM: a header row,
    /// a delimiter row, then the body; without a delimiter row, every row
    /// is body and there is no header). Allocated with `al`.
    pub fn parseMarkdown(al: Allocator, lines: []const []const u8) Allocator.Error!?FlowTable {
        if (lines.len == 0) return null;
        var aligns: []const Align = &.{};
        var header = false;
        var rows_: std.ArrayList([]const []const u8) = .empty;
        for (lines, 0..) |ln, k| {
            if (k == 1) if (try delimiterRow(al, ln)) |a_| {
                aligns = a_;
                header = true;
                continue;
            };
            try rows_.append(al, try pipeCells(al, ln));
        }
        var cols: usize = 0;
        for (rows_.items) |r| cols = @max(cols, r.len);
        if (cols == 0) return null;
        const cells = try al.alloc([]const u8, rows_.items.len * cols);
        for (rows_.items, 0..) |r, ri| for (0..cols) |c| {
            cells[ri * cols + c] = if (c < r.len) r[c] else "";
        };
        return .{ .cols = @intCast(cols), .cells = cells, .header = header, .alignments = aligns };
    }

    /// As a Markdown pipe table (GFM): a line a row, the header's
    /// delimiter row after the first; `|` in a cell escaped.
    pub fn writeMarkdown(t: FlowTable, al: Allocator, out: *std.ArrayList(u8)) Allocator.Error!void {
        for (0..t.rows()) |r| {
            try out.append(al, '|');
            for (0..t.cols) |c| {
                try out.append(al, ' ');
                for (t.cell(r, c)) |ch| {
                    if (ch == '|') try out.append(al, '\\');
                    try out.append(al, ch);
                }
                try out.appendSlice(al, " |");
            }
            try out.append(al, '\n');
            if (r == 0 and t.header) {
                try out.append(al, '|');
                for (0..t.cols) |c| {
                    const al_c: Align = if (c < t.alignments.len) t.alignments[c] else .start;
                    try out.appendSlice(al, switch (al_c) {
                        .start => " --- |",
                        .centre => " :-: |",
                        .end => " --: |",
                    });
                }
                try out.append(al, '\n');
            }
        }
    }
};

/// A place in a track's flow: before item `index`, or `offset` bytes into
/// the markup of the run there.
pub const FlowPos = struct { index: usize, offset: u32 = 0 };

/// One item in a track's flow, with any gap before it, u. Text, tiles and
/// equations share one stream: a tile of any prototype (a blank is a tile
/// of the built-in Blank prototype), a run of markup, or a hard break,
/// which ends its segment so the next item starts the next one.
pub const Item = struct {
    /// Its core ID: given when it first appears in a flow (`Model.syncFlowContent`),
    /// kept through moves and edits, what the flow's `content` order
    /// names. None in a prototype's tile flow.
    id: CoreId = .none,
    gap: f64 = 0,
    /// No break between this item and the next: they belong to one group
    /// (the arrow cluster, a modifier with its key), which breaks as one
    /// while its items stay their own. A hard break is never bound.
    bind: bool = false,
    what: union(enum) {
        tile: TileId,
        run: Run,
        /// A line break: what follows starts the next segment.
        hard_break,
        /// A paragraph separator: ends a paragraph, and starts the next
        /// in the paragraph style it names (null: the track's own) and of
        /// the kind it names.
        paragraph: ParaBreak,
        /// A table: a paragraph of its own (a separator before and after
        /// it, unless it starts or ends the flow).
        table: FlowTable,
    },

    /// Whether this item and `next`, which follows it, are in one group.
    pub fn binds(item: Item, next: Item) bool {
        return item.bind and !item.breaks() and !next.breaks();
    }

    /// Whether it is a line break or a paragraph separator: either ends
    /// its segment.
    pub fn breaks(item: Item) bool {
        return item.what == .hard_break or item.what == .paragraph;
    }

    pub fn tileOf(item: Item) ?TileId {
        return switch (item.what) {
            .tile => |id| id,
            else => null,
        };
    }
};

/// A segment's origin: one row, or one column, of a track, by where its
/// start corner sits, u from the region's origin: `along` the track's
/// length, and `across` it (down for rows, right for columns).
///
/// Segments are made as content flows, never placed by hand: each goes one
/// segment's thickness (plus the track's gap and any paragraph spacing)
/// further across than the one before, and its `along` is where the
/// track's path is at that point across (see `TileRegion.pathAt`). So
/// rows keep an even pitch however the path bends.
pub const Segment = struct {
    along: f64 = 0,
    across: f64 = 0,
};

/// A control point of a track's path: where the path passes, u from the
/// region's origin (`along` its length, `across` it). The path is a
/// smooth curve through its control points, giving an offset along for
/// every point across; it starts at the region's origin unless a control
/// point is there, and runs straight on past the last one.
pub const ControlPoint = struct {
    id: ObjectId = .none,
    along: f64,
    across: f64,
};

/// The value at `x` of the monotone cubic (Fritsch–Carlson) through
/// `pts` (sorted across, distinct): `along` as a function of `across`,
/// level outside them.
fn monotoneCubic(pts: []const ControlPoint, x: f64) f64 {
    const n = pts.len;
    if (n == 0) return 0;
    if (n == 1 or x <= pts[0].across) return pts[0].along;
    if (x >= pts[n - 1].across) return pts[n - 1].along;
    var i: usize = 0;
    while (i + 2 < n and x > pts[i + 1].across) i += 1;
    // The secant slopes, and tangents at each point limited so the curve
    // stays between its neighbours (flat at a peak or a trough).
    const slope = struct {
        fn of(p: []const ControlPoint, k: usize) f64 {
            return (p[k + 1].along - p[k].along) / (p[k + 1].across - p[k].across);
        }
    }.of;
    const tangent = struct {
        fn at(p: []const ControlPoint, k: usize) f64 {
            const last = p.len - 1;
            if (k == 0) return slope(p, 0);
            if (k == last) return slope(p, last - 1);
            const d0 = slope(p, k - 1);
            const d1 = slope(p, k);
            if (d0 * d1 <= 0) return 0;
            // A weighted harmonic mean keeps it monotone.
            const h0 = p[k].across - p[k - 1].across;
            const h1 = p[k + 1].across - p[k].across;
            const w1 = 2 * h1 + h0;
            const w2 = h1 + 2 * h0;
            return (w1 + w2) / (w1 / d0 + w2 / d1);
        }
    }.at;
    const x0 = pts[i].across;
    const h = pts[i + 1].across - x0;
    const t = (x - x0) / h;
    const t2 = t * t;
    const t3 = t2 * t;
    const m0 = tangent(pts, i) * h;
    const m1 = tangent(pts, i + 1) * h;
    return (2 * t3 - 3 * t2 + 1) * pts[i].along + (t3 - 2 * t2 + t) * m0 + (-2 * t3 + 3 * t2) * pts[i + 1].along + (t3 - t2) * m1;
}

/// Which way a region's tracks run: rows, filled left to right and stacked
/// top to bottom, or columns, filled top to bottom and set left to right.
pub const Major = enum { row, column };

/// What a content layout (a track or a region) or a grid sits in: a
/// workspace (the canvas or a frame, by index), or a panel (by index). A
/// workspace is not a container: it holds containers (panels, content
/// layouts, grids, figure placements), never content of its own.
pub const Parent = union(enum) {
    space: usize,
    panel: usize,

    pub fn eql(x: Parent, y: Parent) bool {
        return switch (x) {
            .space => |i| y == .space and y.space == i,
            .panel => |i| y == .panel and y.panel == i,
        };
    }

    /// The panel it is, if it is one.
    pub fn panelIndex(x: Parent) ?usize {
        return switch (x) {
            .panel => |i| i,
            .space => null,
        };
    }
};

/// A track by its parent and its index there.
pub const TrackRef = struct { parent: Parent, region: usize };

/// A flow: a continuous body of content that belongs together (an
/// article, a chapter, a row of keys), poured through the tracks it is
/// assigned to, in order, on any panel. It may be assigned to none
/// (unplaced): its content is kept and shown nowhere. A track belongs to
/// one flow; a track drawn makes a flow of its own.
pub const Flow = struct {
    id: ObjectId = .none,
    name: []const u8 = "",
    /// The tracks it runs through, in order: a core sequence of their
    /// core IDs (`TileRegion.id`), the one record of the order, saved.
    order: IdOrder = .{},
    /// Its content's order: a core sequence of its items' core IDs
    /// (`Item.id`), the record of the order (a tile's sequence number is
    /// its place among the tiles in it). Made from `items` after every
    /// action (`Model.syncFlowContent`); on opening, `items` are put in
    /// its order (`Model.itemsInOrder`).
    content: IdOrder = .{},
    /// The paragraph style of its first paragraph (each later one takes
    /// its separator's); null for none: segments set by their track's
    /// `alignment`.
    paragraph: ?ParaId = null,
    /// The kind of its first paragraph (each later one takes its
    /// separator's).
    first_kind: ParaKind = .body,
    /// The length of the blank put in after each hard break as it is
    /// entered, so a new paragraph starts indented, u; 0 for none. The
    /// blank is an ordinary item: it can be resized or removed.
    indent: f64 = 0,
    /// Its content, in order. A tile thicker than its segment (a 2 u tall
    /// key) reaches into the segments after it, closing the stretch it
    /// covers there; their content flows around it.
    items: std.ArrayList(Item) = .empty,
    /// Where text imported into it came from, in the order it came.
    sources: std.ArrayList(FlowSource) = .empty,
    /// Its flow style (decided 2026-11-23, the owner; shared, as
    /// FrameMaker's catalog formats are, the same evening): the text style
    /// its runs are set in unless given another, the paragraph settings a
    /// paragraph in no style of its own takes, and its leading (its
    /// tracks' baselines). A new flow takes its template's styles
    /// themselves, shared with every flow made from it; a flow overrides
    /// them with styles of its own (a text style based on the template's,
    /// a copy of its paragraph style) and a leading of its own (null:
    /// the template's).
    style: StyleId = .none,
    paragraph_default: ?ParaId = null,
    leading: ?Leading = null,
    /// The template it was copied from.
    template: ObjectId = .none,
    /// A first-order flow (the owner, 2026-12-05): an object of its own,
    /// made in the Browser or its workspace, that tracks are assigned to;
    /// kept when it has no tracks and holds nothing. False for a track's
    /// own flow, made when content is first entered on the track itself
    /// (listed with its track, not under Flows).
    first_order: bool = false,
    /// The entry style its runs are written in (Mnemopyx, 2026-12-05/15):
    /// LaTeX-style, Markdown (no HTML), Typst-style, RTF-style or none;
    /// chosen when it is made, kept with it, never converted between.
    markup: Markup = .latex,

    /// How many tracks it runs through.
    pub fn trackCount(f: *const Flow) usize {
        return f.order.s.len();
    }

    /// Its track `k` (below `trackCount()`), by ID.
    pub fn trackAt(f: *const Flow, k: usize) ObjectId {
        return f.order.s.at(@intCast(k));
    }

    /// Where track `id` stands among its tracks; null if not one of them.
    pub fn trackIndex(f: *const Flow, id: ObjectId) ?usize {
        return if (f.order.s.indexOf(id)) |k| k else null;
    }

    /// Its tracks in order, by ID (`next()`; `index` counts those given).
    /// The order must not change while it runs.
    pub fn trackIds(f: *const Flow) TrackIds {
        return f.order.s.iterator();
    }

    pub const TrackIds = @import("graven_core").Sequence(void).Iterator;
};

/// An order of objects by core ID (a flow's tracks, a flow's content): a
/// core sequence, saved as the list of IDs in order.
pub const IdOrder = struct {
    s: @import("graven_core").Sequence(void) = .empty,

    pub const File = struct { ids: []const CoreId = &.{} };

    pub fn toFile(v: IdOrder, a: Allocator) Allocator.Error!File {
        const ids = try a.alloc(CoreId, v.s.len());
        for (ids, 0..) |*id, k| id.* = v.s.at(@intCast(k));
        return .{ .ids = ids };
    }

    pub fn fromFile(f: File, a: Allocator) !IdOrder {
        var o: IdOrder = .{};
        // A track named twice (a damaged file) is kept once.
        for (f.ids) |id| if (id != .none and !o.s.contains(id)) try o.s.insert(a, o.s.len(), &.{id});
        return o;
    }
};

/// A page layout (plan 10, the pages model the owner approved
/// 2026-12-04): a space whose boundary is a page's trim, its tracks a
/// page's body (`TileRegion.body`: the article's text runs through
/// them) and furniture (running heads, folios: tracks with their own
/// text, whose fields {page}, {pages} and {article} each page fills).
pub const PageLayout = struct {
    w: f64 = 148,
    h: f64 = 210,
};

/// A page an article made (plan 10): which article, and its number
/// from 1.
pub const PageOf = struct {
    article: ObjectId,
    number: u32,
};

/// A range of a flow placed in a content layout (Mnemopyx, 2026-12-19):
/// text imported and edited in a flow is the content's source, the
/// layout (a column of rows on an object) its real presentation; the
/// paragraphs reflow through its rows as an article's do through its
/// pages. What the layout shows is made from the flow after every
/// action (`syncFlowPlacements`), never edited there.
pub const FlowPlacement = struct {
    id: ObjectId = .none,
    /// The flow its text comes from.
    flow: ObjectId,
    /// An item in its first paragraph and one in its last (core IDs, so
    /// the range follows edits): the whole paragraphs from one to the
    /// other are placed. Either gone: the placement keeps what it last
    /// showed and is flagged (`broken`).
    first: CoreId,
    last: CoreId,
    /// The content layout it reflows through (a column of rows, a row
    /// of columns, or a single track).
    target: ObjectId,
};

/// An article (plan 10): a flow set on pages made from a page layout, as
/// many as its text takes (the app counts them as it lays the text out:
/// `pages`, joined to the edit that changed it). Pages are made by
/// `syncArticles` from the layout and the count, never edited as such;
/// their tracks hold the flow in page order. With `facing`, even pages
/// take `layout_left` where it is set (a left-hand page). Its overview,
/// a space of insets of its pages side by side (spreads when facing),
/// is made with them.
pub const Article = struct {
    id: ObjectId = .none,
    name: []const u8,
    layout: ObjectId,
    layout_left: ObjectId = .none,
    flow: ObjectId,
    facing: bool = true,
    pages: u32 = 1,
    /// What the pages were last made from (`layoutSignature`): made
    /// again when it changes.
    made_from: u64 = 0,
};

/// A style template (decided 2026-11-23, the owner): what a new flow's
/// style comes from. A document has a Default one. Its styles are shared
/// by the flows made from it: changing them changes every such flow that
/// does not override them.
pub const StyleTemplate = struct {
    id: ObjectId = .none,
    /// The text style and paragraph style it holds (the document's, kept
    /// for it), and its leading.
    text: StyleId = .none,
    paragraph: ?ParaId = null,
    leading: ?Leading = null,
    /// The flow style each heading level of a flow made from it is set
    /// in (another template: its text and paragraph styles); none: the
    /// heading looks as body text does.
    heading_1: ObjectId = .none,
    heading_2: ObjectId = .none,
    heading_3: ObjectId = .none,

    pub fn heading(t: StyleTemplate, kind: ParaKind) ObjectId {
        return switch (kind) {
            .body => .none,
            .heading_1 => t.heading_1,
            .heading_2 => t.heading_2,
            .heading_3 => t.heading_3,
        };
    }

    pub const named_on_core = true;
};

/// Where imported text came from: the source's URI (relative to the
/// document when it lies in the document's folder, else absolute; a
/// fragment may name a part of it), the SHA-256 of what was read (64 hex
/// digits), so a change since can be seen, and when (Unix seconds).
pub const FlowSource = @import("graven_core").Source;

/// A region holding a track: one flow of items (tiles, blanks, runs of
/// text or equations, hard breaks) poured in order through its segments,
/// rows or columns placed from the region's top-left corner.
/// Leading, the distance from one baseline to the next (decided
/// 2026-11-23, the owner): a quantity kept as typed (see `units`): fixed
/// ("12pt", "5mm") or relative to the prevailing font size ("+2pt",
/// "+3mm", "+10%", "120%").
pub const Leading = units_.Quantity;

/// The unit a measurement is shown and typed in (the owner, 2026-11-26:
/// every measurement carries its unit; Properties shows it as a pop-up
/// beside the value, and picking another converts the value). The value
/// itself stays in base units (mm, degrees, or the property's own), so
/// geometry reads it unchanged; its unit is kept here, by `key`: the
/// object's ID and the property's element id ("12/panel.width"), or the
/// property's id alone for one that belongs to no object.
pub const MeasureUnit = struct {
    key: []const u8,
    unit: units_.Unit,
};
const units_ = @import("zparades_constraint").units;
const exprs_ = @import("zparades_constraint").exprs;
pub const sheet_calc_ = @import("graven_sheet").calc;
pub const sheet_react_ = @import("sheet_react.zig");
const sheet_book_ = @import("graven_sheet").book;
const datasheets_ = @import("graven_sheet").builtins;
const colour_ = @import("graven_colour");

/// A closed track (plan 7, the owner, 2026-12-06): a track whose path
/// closes on itself, its flow's pieces set round it in order (a board's
/// spaces). Where the path turns sharply it breaks into sides: a corner
/// piece, `depth` square, sits on each turn and the side's pieces share
/// the length between corners evenly, each stretched to fit; a smooth
/// path (no turns) spaces them evenly round it. Each piece is turned to
/// its side, its bottom on the outer edge (read from outside) or the
/// inner one. Nothing board-specific: any closed path.
pub const Ring = struct {
    /// Its path, the track's middle line: a rectangle or an ellipse in
    /// the track's soft area moved in by half the depth, or `points`
    /// (mm from the track's origin, in order).
    shape: Shape = .rect,
    points: []const geom.Point = &.{},
    /// Its width across, mm: the pieces' height; corner pieces are this
    /// square.
    depth: f64 = 40,
    /// The corner its flow starts at (from the path's first; on a
    /// rectangle the bottom right), and which way it runs round, as seen.
    start: u32 = 0,
    clockwise: bool = true,
    /// Which edge each piece's bottom is on.
    facing: Facing = .outer,

    pub const Shape = enum { rect, ellipse, path };
    pub const Facing = enum { outer, inner };
};

pub const TileRegion = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    /// Its size in u: a segment's length along, and the room across.
    w: f64,
    h: f64,
    /// mm per u.
    pitch: f64,
    /// A closed track's ring (see `Ring`); null for an open track.
    ring: ?Ring = null,
    /// A region (a reserved space that makes tracks as its content needs
    /// them: a column of rows or a row of columns) or a single track (one
    /// line, placed in advance: a keyboard's row).
    kind: Kind = .region,
    /// The direction its tracks' baselines run, degrees in the panel frame
    /// (0: to the right, -90: down), and how content stands on them: its
    /// rotation from the path's normal, degrees (0: on the baseline, as
    /// text is; 90 on a baseline running down: upright). Horizontal and
    /// vertical are not settings: they are these. A region stacks its
    /// tracks on one side of their direction: a column of rows to the
    /// right (down the panel), a row of columns to the left (across it).
    /// Placement takes the two axis cases (see `oriented`) for now; other
    /// angles are kept and flagged (`unsupported_direction`).
    direction: f64 = 0,
    rotation: f64 = 0,
    /// A single track's turn, degrees anticlockwise about its origin: it
    /// is placed as it would be unturned, then turned whole, its baseline
    /// and what stands on it (a dial's label along its tangent). 0 for a
    /// region, whose tracks run `direction`'s way.
    turn: f64 = 0,
    /// Its transform (the owner, 2026-11-29: track rotation): rotate, skew,
    /// scale about its pivot, after it is placed as made (and after
    /// `turn`); its content is set as unturned, then mapped whole.
    xf: geom.Transform = .{},
    /// The point it turns about, from `origin`, mm (null: its soft area's
    /// centre), and a move after the transform that keeps it drawn where it
    /// was when the pivot changes (`Model.setRegionPivot`).
    pivot: ?geom.Point = null,
    shift: geom.Point = .{ .x = 0, .y = 0 },
    stack: Side = .right,
    /// Its object origin on its soft area; by default the top-left corner,
    /// where `origin` is.
    holds: OriginPoint = .{ .y = .high },
    /// The kind of tile it was made for: what new tiles in it are.
    prototype: ?PrototypeId = null,
    /// The text style it was sized to, if any: its segments are one line
    /// pitch thick (the pitch is the style's baseline-to-baseline distance
    /// when the region was made), and new runs in it take the style.
    style: ?StyleId = null,
    /// Its path's control points, in any order (see `ControlPoint`). The
    /// region's `w` × `h` is the soft area segments are made in; segments
    /// past it are flagged. Control points stay when content no longer
    /// reaches them, so the path keeps its shape.
    path: std.ArrayList(ControlPoint) = .empty,
    /// Space between segments the path continues to, u.
    gap: f64 = 0,
    /// Its leading, as typed: what sets `pitch` (baseline to baseline) for
    /// a region of text; null for its style's own line spacing.
    leading: ?Leading = null,
    /// How each segment's content is set in it: from its start, about its
    /// centre, or back from its end. (Its origin places the segment; this
    /// only arranges what is in it.)
    alignment: Align = .start,
    /// The flow it is assigned to (see `Flow`): the content it holds.
    flow: ObjectId = .none,
    /// On a page layout (plan 10): a body track, the article's text runs
    /// through its copy on each page; else furniture, its own text copied.
    body: bool = false,
    /// A use's track for a sketch's caption (`SketchCaption.id`): made
    /// and kept at its leader's end, its text the caption's base text,
    /// by `syncCaptions`. `.none` for every other track.
    caption: ObjectId = .none,
    /// A caption's track: the base text as last copied into it, to tell
    /// an edit made in it (which gives it text of its own: the owner,
    /// 2026-11-25) from a change to the base.
    caption_copy: []const Item = &.{},
    /// Its text is its own, not the base's: edited in place.
    caption_own: bool = false,
    /// A use's track for a dial's label (`SketchDial.id`), and which:
    /// the label at its `dial_tick`th large tick. Made, kept and removed
    /// by `syncDials`.
    dial: ObjectId = .none,
    dial_tick: u32 = 0,
    /// A track a text sheet drives: the text it last wrote there, to tell
    /// an edit made in the track (which goes into the cell shown) from a
    /// change to the sheet. Null while no sheet drives it.
    sheet_copy: ?[]const u8 = null,


    pub const named_on_core = true;
    pub const Kind = enum { region, track };
    pub const Side = enum { right, left };

    /// The orientation that rows (`.row`: running right, stacking down,
    /// content on the baseline) or columns (`.column`: running down,
    /// stacking right, content upright) have.
    pub fn oriented(m: Major) struct { direction: f64, rotation: f64, stack: Side } {
        return switch (m) {
            .row => .{ .direction = 0, .rotation = 0, .stack = .right },
            .column => .{ .direction = -90, .rotation = 90, .stack = .left },
        };
    }

    /// Rows or columns: the axis case its orientation is nearest (columns
    /// when its baselines run down, else rows).
    pub fn major(r: TileRegion) Major {
        const d = @mod(r.direction + 360, 360);
        return if (@abs(d - 270) < 45) .column else .row;
    }

    /// Whether placement can set it as it is: one of the two axis cases
    /// exactly.
    pub fn supported(r: TileRegion) bool {
        const o = oriented(r.major());
        const d = @mod(r.direction - o.direction + 360, 360);
        const q = @mod(r.rotation - o.rotation + 360, 360);
        return (d < 1e-9 or d > 360 - 1e-9) and (q < 1e-9 or q > 360 - 1e-9) and (r.kind == .track or r.stack == o.stack);
    }

    /// Where an unshaped track's segments attach to its path, u: their
    /// middle. Every segment is bound to the path by its centre.
    pub fn middle(r: TileRegion) f64 {
        return r.segmentLength() / 2;
    }

    /// The path's points, sorted across, into `buf`: its control points, and
    /// a start down the middle (see `middle`) unless a point is there or
    /// before.
    pub fn pathPoints(r: TileRegion, buf: []ControlPoint) []ControlPoint {
        var n: usize = 0;
        for (r.path.items) |cp| if (n < buf.len) {
            buf[n] = cp;
            n += 1;
        };
        var has_start = false;
        for (buf[0..n]) |cp| if (cp.across <= 1e-9) {
            has_start = true;
        };
        if (!has_start and n < buf.len) {
            buf[n] = .{ .along = r.middle(), .across = 0 };
            n += 1;
        }
        std.mem.sort(ControlPoint, buf[0..n], {}, struct {
            fn lt(_: void, x: ControlPoint, y: ControlPoint) bool {
                return x.across < y.across;
            }
        }.lt);
        // Two at one place across: the later one stands.
        var w: usize = 0;
        for (buf[0..n]) |cp| {
            if (w > 0 and @abs(buf[w - 1].across - cp.across) < 1e-9) {
                buf[w - 1] = cp;
            } else {
                buf[w] = cp;
                w += 1;
            }
        }
        return buf[0..w];
    }

    /// Where the path is along at `across`, u: a monotone cubic through
    /// its points (it passes through each, never overshooting them, so a
    /// bend peaks at its point), level before the first and after the last.
    pub fn pathAt(r: TileRegion, across: f64) f64 {
        var buf: [64]ControlPoint = undefined;
        const pts = r.pathPoints(&buf);
        return monotoneCubic(pts, across);
    }

    /// A segment's length, u.
    pub fn segmentLength(r: TileRegion) f64 {
        return if (r.major() == .row) r.w else r.h;
    }

    /// The band of a segment attached to the path at `s`, mm in the
    /// panel frame: a whole segment's length along, centred on `s` (the
    /// path binds each segment by its centre; its paragraph's alignment only
    /// arranges what is in it), one pitch across.
    pub fn boxAt(r: TileRegion, origin: geom.Point, s: Segment) geom.Box {
        const across = s.across * r.pitch;
        const length = r.segmentLength() * r.pitch;
        const shift = (s.along - r.middle()) * r.pitch;
        return if (r.major() == .row)
            .{ .x0 = origin.x + shift, .x1 = origin.x + shift + length, .y1 = origin.y - across, .y0 = origin.y - across - r.pitch }
        else
            .{ .x0 = origin.x + across, .x1 = origin.x + across + r.pitch, .y1 = origin.y - shift, .y0 = origin.y - shift - length };
    }

    /// How far across its reserved space reaches, u: as many segments as
    /// it was drawn out for.
    pub fn crossLength(r: TileRegion) f64 {
        if (r.kind == .track) return 1;
        return if (r.major() == .row) r.h else r.w;
    }

    /// Where the track's boundary is along at `across`, u from its origin:
    /// a whole segment's length centred on the path. The path and the
    /// segment length bound the track, so a bent path takes its boundary
    /// with it.
    pub fn edgesAt(r: TileRegion, across: f64) [2]f64 {
        const c = r.pathAt(across);
        return .{ c - r.middle(), c + r.middle() };
    }

    /// The box around the track's boundary, mm in the panel frame: its
    /// reserved space as the path shifts it along.
    pub fn bounds(r: TileRegion, origin: geom.Point) geom.Box {
        var lo: f64 = 0;
        var hi: f64 = r.segmentLength();
        const n: usize = 64;
        const reach = r.crossLength();
        for (0..n + 1) |k| {
            const e = r.edgesAt(reach * @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(n)));
            if (k == 0) {
                lo = e[0];
                hi = e[1];
            }
            lo = @min(lo, e[0]);
            hi = @max(hi, e[1]);
        }
        var b = r.softArea(origin);
        if (r.major() == .row) {
            b.x0 = origin.x + lo * r.pitch;
            b.x1 = origin.x + hi * r.pitch;
        } else {
            b.y1 = origin.y - lo * r.pitch;
            b.y0 = origin.y - hi * r.pitch;
        }
        return b;
    }

    /// The space reserved for its segments as drawn out, mm in the panel
    /// frame: unshaped, the track's boundary; its frame for constraints.
    pub fn softArea(r: TileRegion, origin: geom.Point) geom.Box {
        return .{ .x0 = origin.x, .x1 = origin.x + r.w * r.pitch, .y1 = origin.y, .y0 = origin.y - r.h * r.pitch };
    }

    /// The point its transform turns about, mm in the panel frame as
    /// placed unturned.
    pub fn pivotAt(r: TileRegion, origin: geom.Point) geom.Point {
        if (r.pivot) |p| return .{ .x = origin.x + p.x, .y = origin.y + p.y };
        const b = r.softArea(origin);
        return .{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 };
    }

    /// Its content as placed unturned to where it is drawn: its `turn`
    /// about its origin, then its transform about its pivot, then its
    /// shift. Null when it has none.
    pub fn matrix(r: TileRegion, origin: geom.Point) ?geom.Affine {
        if (r.turn == 0 and r.xf.isIdentity() and r.shift.x == 0 and r.shift.y == 0) return null;
        var m: geom.Affine = .identity;
        if (r.turn != 0) m = (geom.Transform{ .rotate = std.math.degreesToRadians(r.turn) }).about(origin);
        if (!r.xf.isIdentity()) m = m.then(r.xf.about(m.apply(r.pivotAt(origin))));
        return m.then(geom.Affine.translate(r.shift.x, r.shift.y));
    }

    /// Its position is on core (`logic.places`, `Model.posOf`).
    pub const placed_on_core = true;
};

/// The length along a track, or across tracks.
pub const Axis = enum { along, across };

/// How an object on a panel makes the tracks under it flow: not at all,
/// around its bounding box, or around its ink (the exact outline of its
/// marks), either grown by its clearance.
pub const Wrap = enum { none, bounds, ink };

/// Line art placed on a panel: shapes in its own frame, set at `at`.
pub const PanelArt = struct {
    id: ObjectId = .none,
    name: []const u8,
    /// Where its frame's origin sits, mm in the panel frame.
    at: geom.Point,
    /// Its shapes, back to front, mm in its own frame (y up).
    shapes: []const art_.Shape,
    /// Whether what it lies over flows around it, and how.
    wrap: Wrap = .ink,
    /// Whether the tracks under it flow around it. When not, their tiles
    /// stay under it, and only labels (a key's legend) wrap around it.
    wrap_tracks: bool = true,
    /// Space kept between it and the content flowing around it, mm.
    clearance: f64 = 1,
    /// Its object origin on its shapes' bounds.
    holds: OriginPoint = .{},
    /// The primitive it was drawn as, if any (so a corner radius can be
    /// changed).
    prim: art_.Primitive = .free,
    /// A cutout: on a panel, a hole cut through it. Drawn as an outline,
    /// never filled, and its SVG is a hole in the panel's outline.
    cutout: bool = false,
    /// The figure it is a placement of (its id), if any: its shapes are
    /// that figure's ink, its frame's origin at the ink's bottom left,
    /// made again when the figure changes or it is resized.
    figure: ObjectId = .none,
    /// A figure's placement's border (its margin is the clearance).
    border: FigureBorder = .{},
    /// Made from its panel's sketch (`Panel.sketch`): the sketch's ink, or
    /// a cutout from one of its cutout fills. Made again whenever the
    /// sketch is accepted or its drawing changes; never edited by hand.
    sketch_ink: bool = false,
    /// Made from panel tile `tile`'s drawing (its prototype's `OnPanel`
    /// sketch), with the panel's sketch ink (`sketch_ink` is set too):
    /// made again whenever that is; never edited by hand.
    tile: TileId = .none,
    /// A figure placement's ink width as written in a file, in place of
    /// its shapes (made again from the figure on reading at this width;
    /// `forSaving`). Not kept up to date in memory.
    ink_w: f64 = 0,
    /// Its transform (rotate, skew, scale) about its pivot, over its
    /// shapes as made (the owner, 2026-11-29).
    xf: geom.Transform = .{},
    /// The point it turns about, in its own frame (the owner, 2026-11-29:
    /// its centre unless another point is chosen). Null: its centre.
    pivot: ?geom.Point = null,
    /// A move after the transform, kept so the pivot can be changed with
    /// the drawing unchanged (`Model.setArtPivot`).
    shift: geom.Point = .{ .x = 0, .y = 0 },

    /// The point it turns about, in its own frame.
    /// As written to a file: a sketch's ink keeps no shapes there, being
    /// made again from the sketch on reading (`Model.restoreDerived`).
    /// A figure's placement keeps only its ink's width, its shapes made
    /// again from the figure at that width.
    pub fn forSaving(pa: PanelArt) PanelArt {
        var v = pa;
        if (v.sketch_ink) {
            v.shapes = &.{};
        } else if (v.figure != .none and v.shapes.len > 0) {
            v.ink_w = figure_.inkBounds(v.shapes).width();
            v.shapes = &.{};
        }
        return v;
    }
    pub fn pivotLocal(p: PanelArt) geom.Point {
        if (p.pivot) |q| return q;
        const lb = p.localBox();
        if (lb.isEmpty()) return .{ .x = 0, .y = 0 };
        return .{ .x = (lb.x0 + lb.x1) / 2, .y = (lb.y0 + lb.y1) / 2 };
    }

    /// Its outline, if it is one closed path (one shape, one contour):
    /// what Make panel can take as a panel's edge.
    pub fn closedPath(p: PanelArt) ?geom.Region {
        if (p.shapes.len != 1 or p.shapes[0].outline.wires.len != 1) return null;
        return p.shapes[0].outline;
    }

    /// Its shapes' bounds in its own frame, untransformed.
    pub fn localBox(p: PanelArt) geom.Box {
        var b: geom.Box = .empty;
        for (p.shapes) |s| b = b.join(s.outline.bounds());
        return b;
    }

    /// Its own frame to the panel frame: its transform about its object
    /// origin, then moved to `at`.
    pub fn matrix(p: PanelArt) geom.Affine {
        const t = geom.Affine.translate(p.at.x + p.shift.x, p.at.y + p.shift.y);
        if (p.xf.isIdentity()) return t;
        return p.xf.about(p.pivotLocal()).then(t);
    }

    /// A figure placement's border (box or wrap) at its clearance, in the
    /// panel frame: made round its ink as made, then transformed with it.
    pub fn borderOutline(p: PanelArt, a: std.mem.Allocator) std.mem.Allocator.Error!geom.Region {
        if (p.xf.isIdentity() and p.shift.x == 0 and p.shift.y == 0) return p.border.outline(a, p.box(), p.clearance);
        const o = try p.border.outline(a, p.localBox(), p.clearance);
        return o.transformed(a, p.matrix()) catch return error.OutOfMemory;
    }

    /// Its shapes' bounds, mm in the panel frame (as transformed).
    pub fn box(p: PanelArt) geom.Box {
        if (p.xf.isIdentity() and p.shift.x == 0 and p.shift.y == 0) {
            const b = p.localBox();
            if (b.isEmpty()) return b;
            return .{ .x0 = b.x0 + p.at.x, .x1 = b.x1 + p.at.x, .y0 = b.y0 + p.at.y, .y1 = b.y1 + p.at.y };
        }
        const m = p.matrix();
        var b: geom.Box = .empty;
        for (p.shapes) |s| b = b.join(geom.mappedBounds(s.outline, m));
        return b;
    }
};

/// A space: the canvas, or a frame. A workspace, not a container: it has
/// its own coordinates and holds containers (its panels, those whose
/// `space` is it; the content layouts and grids set straight on it; figure
/// placements and images), its construction lines and its selection
/// groups, never loose content.
pub const Space = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    /// True while the name is one the app gave it (Frame 1).
    default_name: bool = false,
    /// Content layouts (tracks and regions) set straight on it, in its
    /// coordinates.
    regions: std.ArrayList(TileRegion) = .empty,
    /// Tables set straight on it (plan 4).
    tables: std.ArrayList(CanvasTable) = .empty,
    /// Grids set straight on it.
    grids: std.ArrayList(Grid) = .empty,
    /// The frame's boundary in its own coordinates, mm; null for the canvas,
    /// which has none. Content past it is flagged, not refused.
    bound: ?geom.Box = null,
    groups: std.ArrayList(Group) = .empty,
    /// Generated objects placed in it (see `Generated`).
    generated: std.ArrayList(Generated) = .empty,
    /// 3D models placed in it (see `PlacedModel`).
    models: std.ArrayList(PlacedModel) = .empty,
    /// Sketches projected into its 3D objects, in order (see `Projection`).
    projections: std.ArrayList(Projection) = .empty,
    /// Its reference planes, in 3D (see `RefPlane`).
    ref_planes: std.ArrayList(RefPlane) = .empty,
    /// Insets: views of other spaces placed in this one. (Saved as
    /// `views`, the name the file and the op log know.)
    views: std.ArrayList(Inset) = .empty,
    /// Its layers, bottom first. There is always one at least.
    layers: std.ArrayList(Layer) = .empty,
    /// The layer an object with no layer of its own (`.none`) is on; the
    /// space's loose objects are on it.
    base_layer: ObjectId = .none,
    /// Raster images placed in it.
    images: std.ArrayList(Image) = .empty,
    /// Figures placed in it, each with its own boundary.
    figure_places: std.ArrayList(FigurePlace) = .empty,
    /// Insets of the document's sketches placed in it: what is drawn in it
    /// with a sketch. (Saved as `sketch_views`.)
    sketch_views: std.ArrayList(SketchInset) = .empty,
    /// Construction lines: infinite lines, guides for alignment and
    /// attachment, never drawn as output (a canvas or a frame holds no
    /// drawing of its own).
    guides: std.ArrayList(Guide) = .empty,
    /// A sketch's own space (the owner, 2026-11-25): the sketch's ID. It
    /// holds that sketch's one view, at its origin, and nothing else; it is
    /// not a frame (never listed with them, never output, never a place to
    /// move to). Removed with the sketch.
    home: ObjectId = .none,
    /// A flow's own space, its workspace (the owner, 2026-12-05): the
    /// flow's ID. It holds one galley, a reading placement of the whole
    /// flow (`Model.isReading`), and nothing else; like a sketch's own
    /// space it is never listed with the frames nor output. Removed with
    /// the flow.
    galley: ObjectId = .none,
    /// A page layout (plan 10): its trim is its boundary.
    page_layout: ?PageLayout = null,
    /// A page an article made (plan 10).
    page: ?PageOf = null,
    /// An article's overview (plan 10): the article's ID. Insets of its
    /// pages, made with them.
    pages_of: ObjectId = .none,
    /// The layers the editor draws besides the document's (the grid, the
    /// axes, the check results, the construction lines, the flow marks):
    /// in the space's stack, so the document's (the owner, 2026-11-22):
    /// each shown or not, and where among the document's layers.
    overlays: Overlays = .{},
    /// The grid's spacing, mm; 0: adaptive, decades of the units that
    /// follow the zoom. How the grid is drawn (lines, dots, pluses) is the
    /// editor's preference, not the document's.
    grid_spacing: f64 = 0,

    /// Whether it is an object's own space (a sketch's or a flow's), not
    /// the canvas or a frame.

        pub const named_on_core = true;
    pub fn own(sp: Space) bool {
        return sp.home != .none or sp.galley != .none;
    }

    /// The index of layer `id` (`.none` meaning the base layer).
    pub fn layerIndex(sp: Space, id: ObjectId) ?usize {
        const want = if (id == .none) sp.base_layer else id;
        for (sp.layers.items, 0..) |l, i| if (l.id == want) return i;
        return null;
    }
};

/// What holds a construction line's direction.
pub const GuideLock = enum {
    /// Turned freely.
    free,
    /// Its angle kept; it moves parallel.
    angle,
    /// Horizontal (angle 0).
    horizontal,
    /// Vertical (angle 90).
    vertical,
};

/// A construction line (decided 2026-11-21): an infinite line in a space,
/// through `at` at `angle`. On a canvas it runs on without end (drawn
/// where it crosses the view); in a frame it ends at the frame's
/// boundary. Never output: an alignment guide and an attachment for
/// containers.
pub const Guide = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    /// A point it passes through, mm in the space, is its position
    /// (`Model.placeOf`).
    /// Its direction, degrees anticlockwise from the x axis, in [0, 180).
    angle: f64,
    lock: GuideLock = .free,


        pub const named_on_core = true;
    /// Its unit direction.
    pub fn dir(g: Guide) geom.Point {
        const r = g.angle * std.math.pi / 180;
        return .{ .x = @cos(r), .y = @sin(r) };
    }

    /// The part of it through `at` (its position) inside box `b`, or
    /// null where it misses it.
    pub fn clip(g: Guide, at: geom.Point, b: geom.Box) ?[2]geom.Point {
        return clipLine(at, g.dir(), b);
    }

    /// How far point `p` is from it, through `at` (its position), mm.
    pub fn distance(g: Guide, at: geom.Point, p: geom.Point) f64 {
        const d = g.dir();
        return @abs((p.x - at.x) * d.y - (p.y - at.y) * d.x);
    }

    /// Its position is on core (`logic.places`, `Model.posOf`).
    pub const placed_on_core = true;
};

/// The angle in [0, 180) of the line through `a` and `b`, degrees.
pub fn lineAngle(a: geom.Point, b: geom.Point) f64 {
    var deg = std.math.atan2(b.y - a.y, b.x - a.x) * 180 / std.math.pi;
    while (deg < 0) deg += 180;
    while (deg >= 180) deg -= 180;
    return deg;
}

/// The infinite line through `p` along unit direction `d`, clipped to box
/// `b` (Liang–Barsky): its two ends, or null where it misses.
pub fn clipLine(p: geom.Point, d: geom.Point, b: geom.Box) ?[2]geom.Point {
    var t0: f64 = -std.math.inf(f64);
    var t1: f64 = std.math.inf(f64);
    const sides = [_]struct { dd: f64, lo: f64, hi: f64, at: f64 }{
        .{ .dd = d.x, .lo = b.x0, .hi = b.x1, .at = p.x },
        .{ .dd = d.y, .lo = b.y0, .hi = b.y1, .at = p.y },
    };
    for (sides) |sd| {
        if (@abs(sd.dd) < 1e-12) {
            if (sd.at < sd.lo or sd.at > sd.hi) return null;
            continue;
        }
        var ta = (sd.lo - sd.at) / sd.dd;
        var tb = (sd.hi - sd.at) / sd.dd;
        if (ta > tb) std.mem.swap(f64, &ta, &tb);
        t0 = @max(t0, ta);
        t1 = @min(t1, tb);
    }
    if (!(t0 <= t1)) return null;
    return .{ .{ .x = p.x + d.x * t0, .y = p.y + d.y * t0 }, .{ .x = p.x + d.x * t1, .y = p.y + d.y * t1 } };
}

/// How a layer's content combines with what lies under it.
pub const Blend = enum { normal, multiply, screen };

/// What makes a layer's content: a process, or none (a guide or reference
/// layer, shown but not made).
pub const Output = enum {
    none,
    print,
    engrave,
    cut,
    mill,

    /// Whether opacity and blending mean anything to it: only to what is
    /// seen (the screen) and printed.
    pub fn blends(o: Output) bool {
        return o == .none or o == .print;
    }
};

/// A layer of a space: what it shows, whether it can be changed, how it
/// is composited, and what makes it.
/// One of the editor's own layers in a space's stack (`Space.overlays`).
pub const Overlay = enum { grid, axes, check_strokes, check_gaps, check_other, simulation, guides, flow_marks, constraints };

/// An editor layer in a space's stack: shown or not, and how many of the
/// space's layers lie below it (`maxInt`: above them all).
pub const OverlayState = struct {
    shown: bool = true,
    below: u16 = std.math.maxInt(u16),
};

/// Each editor layer's state, by name (so a file read without one gives
/// it its default): the grid and the axes at the back, the rest in front.
pub const Overlays = struct {
    grid: OverlayState = .{ .below = 0 },
    axes: OverlayState = .{ .below = 0 },
    check_strokes: OverlayState = .{},
    check_gaps: OverlayState = .{},
    check_other: OverlayState = .{},
    simulation: OverlayState = .{},
    guides: OverlayState = .{},
    flow_marks: OverlayState = .{},
    constraints: OverlayState = .{},

    pub fn get(o: Overlays, w: Overlay) OverlayState {
        return switch (w) {
            inline else => |t| @field(o, @tagName(t)),
        };
    }

    pub fn set(o: *Overlays, w: Overlay, v: OverlayState) void {
        switch (w) {
            inline else => |t| @field(o, @tagName(t)) = v,
        }
    }
};

pub const Layer = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
        pub const named_on_core = true;

};

/// An object's position in its parent's frame, mm (units parked until
/// before 1.0, Mnemopyx 2026-12-16).
pub const Position = struct { x: f64 = 0, y: f64 = 0 };

/// A layer's look: kept by the layer's core ID in a core facet
/// (`LogicStore.looks`), saved with the layer in `LogicFile`.
pub const LayerLook = struct {
    visible: bool = true,
    locked: bool = false,
    /// 0 (clear) to 1.
    opacity: f64 = 1,
    blend: Blend = .normal,
    output: Output = .print,
    /// The kinds of thing on it that are not drawn (construction, ink,
    /// dimensions …: `tags.Tag`); the view's, output is not changed.
    hidden: tags_.Tags = .{},
};

/// A raster image placed in a space at a physical size. Its file (PNG or
/// JPEG) is stored in the document.
/// A sketch drawn in a space: its geometry and constraints (see
/// `zparades_sketch`), in its own frame, whose origin sits at `at`.
/// A caption of a sketch (the owner, 2026-11-25: captions are the
/// sketch's): its leader is the sketch's own geometry; the text is held
/// at the leader's end, in a track made with it (its base: the text
/// typed there is the base example every use shows) and in a track of
/// each other use (a sketch panel's), made and kept there by
/// `syncCaptions`.
pub const SketchCaption = struct {
    id: ObjectId = .none,
    /// Its name, which a text sheet's row finds it by (its base track's
    /// when made: Caption1).
    name: []const u8 = "",
    /// The leader's end, where the text is held.
    end: sketch_.PointRef,
    /// The leader runs right (the text's left edge on its end), else left.
    right: bool,
    style: StyleId,
    /// Its track's line pitch and length, mm.
    pitch: f64,
    length: f64,
    /// The track it was made with.
    base: ObjectId,
    /// Its leader: a connection in the sketch (`Sketch.connectors`).
    connector: u32 = 0,
    /// Where the leader's end was (in the sketch) when it and the text
    /// last agreed: the end moved since, the text follows it; else the
    /// text moved, and the leader's end follows the text's side
    /// (`constrain.followCaptions`; the owner, 2026-12-01).
    held: ?geom.Point = null,
};

/// A dial's labels (the owner, 2026-11-28): a sequence of glyphs round
/// a dial (`sketch_.composite.addDial`), one at each large tick from its
/// first angle on, in its own track in every use of the sketch (made and
/// kept there by `syncDials`), each one's text a cell of a sheet's column:
/// row k at tick k. Its sheet is held by ID; its column by place, its
/// name kept as last seen so it is found again should columns move.
pub const SketchDial = struct {
    id: ObjectId = .none,
    /// The dial: an object (group) of the sketch.
    object: u32,
    sheet: ObjectId = .none,
    column: []const u8 = "",
    col: usize = 0,
    style: StyleId,
    /// Each label's track: its line pitch and length, mm.
    pitch: f64,
    length: f64,
    /// Upright (every label's baseline level), else along the dial's
    /// tangent, tops outward, turned on by `offset` degrees.
    upright: bool = true,
    offset: f64 = 0,
};

/// A list item by pointer: `it` (a pointer to an item), or, for a list
/// of pointers into space objects (`Model.adopt`), what it points to.
pub fn itemOf(it: anytype) ItemOf(@TypeOf(it)) {
    return if (comptime @typeInfo(@typeInfo(@TypeOf(it)).pointer.child) == .pointer) it.* else it;
}

pub fn ItemOf(comptime P: type) type {
    const C = @typeInfo(P).pointer.child;
    return if (@typeInfo(C) == .pointer) C else P;
}

pub const SketchItem = struct {
    id: ObjectId = .none,
    /// True while the name is one the app gave it (Sketch 1).
    default_name: bool = false,
    sketch: sketch_.Sketch,
    /// Bumped by every edit, so what is solved from it (its instances) is
    /// solved again.
    version: u32 = 0,
    /// The ready-made shape it was made as (it may have been edited since).
    shape: ?ShapeSketch = null,
    /// While a draft is being edited (the sketch editor's changes not yet
    /// accepted): the sketch as last accepted, which every use reads (its
    /// drawings and their placements, panels, stamps, layout constraints
    /// naming its points). Null when nothing is pending. Changes reach the
    /// uses only when accepted (`acceptSketch`: Update, Finish), so the
    /// user controls when they propagate (the owner, 2026-11-25).
    accepted: ?sketch_.Sketch = null,
    /// The drawing (a figure over it) the sketch editor inks and fills in:
    /// one of its ink contexts (the owner, 2026-11-25: several drawings
    /// over one sketch, often one per process). `.none`: its first.
    drawing: ObjectId = .none,
    /// Its captions (Add caption): every use of the sketch shows each as
    /// a track of its own (`syncCaptions`).
    captions: std.ArrayList(SketchCaption) = .empty,
    /// Its dials' labels (`SketchDial`).
    dials: std.ArrayList(SketchDial) = .empty,
    /// The face it is drawn on, where it is on one (`.panel` `.none`:
    /// none): a pad or pocket made from it starts there.
    support: SketchSupport = .{},

    /// What its uses read: the accepted sketch while a draft is pending,
    /// else the sketch itself.
    pub fn used(it: *SketchItem) *sketch_.Sketch {
        if (it.accepted) |*a| return a;
        return &it.sketch;
    }

    pub fn usedConst(it: *const SketchItem) *const sketch_.Sketch {
        if (it.accepted) |*a| return a;
        return &it.sketch;
    }

    pub const named_on_core = true;
};

/// The sketches Graven offers ready-made (see `Model.addShapeSketch`):
/// closed shapes centred on their origin, sized by parameters `w` and `h`
/// (and `r`, a rounded rectangle's corner radius). A hexagon's corners
/// point up and down, its flat sides `w` apart and its top and bottom
/// corners `h` (regular when `h` is `w` · 2/√3).
pub const ShapeSketch = enum { circle, rectangle, rounded_rectangle, slot, hexagon };

/// An inset of a sketch placed in a space: what shows there of the
/// sketch, its origin at `at`. A sketch is the document's; drawing one on a
/// canvas or in a frame places an inset of it there. (The op log's actions
/// on it keep their old names: `addSketchView` and the rest.)
pub const SketchInset = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    /// The sketch (its `SketchItem.id`).
    sketch: ObjectId,



    /// Its position is on core (`logic.places`, `Model.posOf`).
    pub const placed_on_core = true;
};

/// One change to a sketch, as `editSketch` makes it (in the sketch's own
/// frame, mm and radians).
pub const SketchEdit = union(enum) {
    point: struct { at: geom.Point, construction: bool = false },
    /// External geometry (`sketch_.composite.addExternal`): polylines in
    /// the sketch's plane, fixed, made as the app projected them from 3D
    /// reference `reference`'s face `face` (kept as the object's
    /// properties), construction unless `construction` is false.
    external: struct { curves: []const []const geom.Point, reference: ObjectId = .none, face: u32 = 0, construction: bool = true },
    segment: struct { a: geom.Point, b: geom.Point, construction: bool = false },
    /// As a library object (`sketch_.library.addCircle`: its radius its
    /// parameter) when `object`.
    circle: struct { c: geom.Point, r: f64, construction: bool = false, object: bool = false },
    /// About `c`, counter-clockwise from `a` to `b`'s angle.
    /// As a library object (`sketch_.library.addArc`: its radius, start
    /// and end angles its parameters) when `object`.
    /// Drawn `by` (`sketch_.geometry.ArcBy`), which is how it is shown and
    /// edited: a three-point arc keeps `through` as its third point.
    arc: struct { c: geom.Point, a: geom.Point, b: geom.Point, by: sketch_.geometry.ArcBy = .centre, through: ?geom.Point = null, construction: bool = false, object: bool = false },
    line: struct { through: geom.Point, angle: f64 },
    ray: struct { o: geom.Point, angle: f64 },
    /// An array's geometry (see `sketch_.arrays`): polar, centred at `at`
    /// out to `to` (its first border there), `cols` round and `rows`
    /// rings over `sweep` degrees; or rectangular, `cols` × `rows` cells
    /// between corners `at` and `to`.
    array: struct { polar: bool, at: geom.Point, to: geom.Point, cols: u32, rows: u32, sweep: f64 = 360 },
    /// A polar grid, a macro object (`sketch_.composite.addPolarGrid`):
    /// about `c`, from radius `r[0]` to `r[1]` and angle `t[0]` to `t[1]`
    /// (radians, either order; a turn apart: all the way round), `cols`
    /// sections round and `rings` out.
    polar_grid: struct { c: geom.Point, r: [2]f64, t: [2]f64, cols: u32, rings: u32 },
    /// A dial, a macro object (`sketch_.composite.addDial`): about `c`,
    /// its radii outer, large ticks' and small ticks' inner ends, labels;
    /// from angle `t[0]` to `t[1]` (radians: the order is the way it
    /// runs), `large` large ticks' intervals, `small` small ticks between
    /// two large.
    dial: struct { c: geom.Point, radii: [4]f64, t: [2]f64, large: u32, small: u32 },
    /// A tessellation, a macro object (`sketch_.composite.addTessellation`):
    /// the smallest closed path of the sketch's curves round `at` filled
    /// with tiles of `sides` (3, 4, 6), one centred at `at`, `spacing` mm
    /// apart centre to centre (0: a fifth of the area's smaller side).
    /// `level`: which of the areas round `at` it fills
    /// (`sketch_.pieces.areasAround`, smallest first: 0 the face there,
    /// then the closed paths round it); past the last, the last.
    tessellate: struct { at: geom.Point, sides: u32 = 6, spacing: f64 = 0, whole: bool = false, level: u32 = 0 },
    /// Tessellation geometry `g`'s area with the area round `at` (at
    /// `level`, as `tessellate`'s) added, or taken out where it has its
    /// pieces already (even-odd: a face beside it joined, a path inside it
    /// a hole).
    tessellate_area: struct { g: u32, at: geom.Point, level: u32 = 0 },
    /// A tessellation filling the closed paths pieces `found` make
    /// (chosen first: combined even-odd), one tile centred in their box.
    tessellate_pieces: struct { found: []const sketch_.pieces.Found, sides: u32 = 6, whole: bool = false },
    /// A regular polygon (see `sketch_.polygon`) of `sides`, centred at
    /// `c`, a corner at `corner`.
    polygon: struct { c: geom.Point, corner: geom.Point, sides: u32, construction: bool = false },
    /// A round-rect, a library object (`sketch_.library.addRoundRect`):
    /// in box `b`, about its centre (mirrored about it) or not, corner
    /// radius `r` (0: a fifth of its shorter side).
    round_rect: struct { variant: sketch_.library.RoundRectVariant, b: geom.Box, r: f64 = 0, construction: bool = false },
    /// An ellipse, or with `ends` (values of its t) an elliptical arc,
    /// a library object (`sketch_.library.addEllipse`): about `c`, its
    /// first semi-axis to `major`, its second `b` long.
    ellipse: struct { c: geom.Point, major: geom.Point, b: f64, ends: ?[2]f64 = null, construction: bool = false },
    /// A cubic Bézier curve (`sketch_.Sketch.addBezier`): its start, the
    /// start's handle, the end's handle and its end, in that order.
    bezier: struct { p: [4]geom.Point, construction: bool = false },
    /// Bézier curve `g` pulled so its point at `t` goes to `to`
    /// (`sketch_.Sketch.pullBezier`): its handles move, its ends stay.
    bezier_pull: struct { g: u32, t: f64, to: geom.Point },
    /// A picture, a library object (`sketch_.library.addPicture`): its
    /// window `window`, showing image `image` (by ID) fitted as `fit`
    /// says; named `name` (a piece's sheet row gives it its image by that
    /// name).
    picture: struct { window: geom.Box, image: ObjectId = .none, aspect: f64 = 1, name: []const u8 = "", fit: sketch_.library.Fit = .cover },
    /// A picture's name and image set.
    picture_link: struct { object: sketch_.GroupId, name: []const u8, image: ObjectId = .none, aspect: f64 = 1 },
    /// A picture held to its window another way (`sketch_.library.setFit`).
    picture_fit: struct { object: sketch_.GroupId, fit: sketch_.library.Fit },
    /// A rectangle, a library object (`sketch_.library.addRect`).
    rect: struct { variant: sketch_.library.RoundRectVariant, b: geom.Box, construction: bool = false },
    /// A slot, a library object (`sketch_.library.addSlot`): its ends'
    /// centres `c0` and `c1`, radius `r`.
    slot: struct { c0: geom.Point, c1: geom.Point, r: f64, construction: bool = false },
    /// A topology builder's path drawn into the sketch
    /// (`sketch_.from_path`): one curve per step, joined, its recorded
    /// constraints the sketch's. Expression `i` of its values is
    /// `exprs[i]`, evaluated with the sketch's parameters (sheet cells
    /// among them, `sheet.row.column`) and kept as its dimension's
    /// expression. Returns the first curve.
    path: struct { path: topo_.builder.Path, exprs: []const []const u8 = &.{} },
    /// An arc slot, a library object (`sketch_.library.addArcSlot`): about
    /// `c`, along radius `r` counter-clockwise from `t0` to `t1`
    /// (radians), `w` wide, its ends round or flat.
    arc_slot: struct { ends: sketch_.library.ArcSlotEnds, c: geom.Point, r: f64, t0: f64, t1: f64, w: f64, construction: bool = false },
    /// A corner rounded or cut (`sketch_.fillet.add`): between straight
    /// edges `a` and `b`, each keeping the side of the corner its `keep`
    /// point is on; the fillet's radius or the chamfer's distance `size`.
    /// The corner is kept, its constraints moved onto it.
    fillet: struct { kind: sketch_.fillet.Kind, a: u32, keep_a: geom.Point, b: u32, keep_b: geom.Point, size: f64, construction: bool = false },
    /// A library object's parameter applied (`sketch_.library.apply`): its
    /// geometry changed to measure `value` (mm, or radians) for one solve,
    /// nothing held after.
    param_apply: struct { object: sketch_.GroupId, param: u32, value: f64 },
    /// A library object exploded (`sketch_.library.explode`): the object
    /// and its parameters gone, its geometry and constraints ordinary.
    explode: sketch_.GroupId,
    /// An object's transform set (`sketch_.library.setTransform`): any 2D
    /// matrix over its geometry as it is (the owner, 2026-11-29).
    object_transform: struct { object: sketch_.GroupId, xf: geom.Transform },
    /// The point an object turns about (null: its middle).
    object_pivot: struct { object: sketch_.GroupId, point: ?sketch_.PointRef },
    /// A composite object's construction property set (sides, columns,
    /// rings, rows): the object made again where it is
    /// (`sketch_.composite.setProp`).
    object_prop: struct { object: sketch_.GroupId, name: []const u8, value: f64 },
    /// A composite object moved, turned or sized to `to` (its geometry
    /// mapped there, its IDs kept: `sketch_.composite.place`).
    object_place: struct { object: sketch_.GroupId, to: sketch_.composite.Placement },
    /// A composite object (or group) removed whole: its members, the
    /// constraints on them, the group.
    remove_object: sketch_.GroupId,
    /// Geometry made construction or profile (the owner, 2026-12-02: one
    /// toggle for every kind, `sketch_.composite.setTags`): one in an
    /// object sets the object's tag. One step, however many.
    construction: struct { gs: []const sketch_.GeomId, on: bool },
    remove: sketch_.GeomId,
    constrain: sketch_.Constraint,
    unconstrain: sketch_.ConstraintId,
    value: struct { c: sketch_.ConstraintId, value: f64 },
    /// A point moved towards `to` as far as its constraints let it.
    drag: struct { p: sketch_.PointRef, to: geom.Point },
    /// A straight segment moved by `by` (`Sketch.dragSegment`).
    drag_segment: struct { g: sketch_.GeomId, by: geom.Point },
    /// Geometry moved by `by` together (a selected path dragged as a unit:
    /// `Sketch.dragGeoms`).
    drag_geoms: struct { gs: []const sketch_.GeomId, by: geom.Point },
    /// A dimension made reference (it reports) or driving again.
    reference: struct { c: sketch_.ConstraintId, on: bool },
    /// Where a dimension is drawn.
    place: struct { c: sketch_.ConstraintId, place: sketch_.constraint.dimension.Placement },
    /// A dimension's expression (empty: its plain value).
    expr: struct { c: sketch_.ConstraintId, text: []const u8 },
    /// A parameter added or changed.
    param: struct { name: []const u8, expr: []const u8 },
    unparam: []const u8,
    /// Construction geometry output while a parameter is not 0 (empty name:
    /// never).
    physical_when: struct { g: sketch_.GeomId, param: []const u8 },
    /// Where two curves cross, made a point held on both (one already
    /// there is used): a constraint's target. Returns the point's ID.
    crossing: sketch_.pieces.Crossing,
    /// A grid along a path (the owner, 2026-11-30: marks along a "wire"):
    /// the path pieces `found` make, marked in `count` equal parts
    /// (`sketch_.wires`). Returns its index in the sketch's wires.
    wire: struct { found: []const sketch_.pieces.Found, count: u32 },
    /// Wire `w`'s parts, and every how many marks one is drawn longer
    /// (0: none).
    /// Where its marks start, mm along the path (`offset`).
    wire_count: struct { w: u32, count: u32, major: u32 = 0, offset: f64 = 0 },
    /// Wire `w` taken away (its marks gone; the path stays).
    unwire: u32,
};

/// An image file kept in the document (PNG or JPEG, its bytes as they
/// were), by name: what image fills paint with (`figure.Pattern.image`).
/// One file, used by any number of fills.
/// The raster formats Graven reads (`graven_format_image`), each image's
/// saved by name beside its bytes.
pub const ImageFormat = @import("graven_format_image").Format;

pub const ImageFile = struct {
    id: ObjectId = .none,
    name: []const u8,
    px_w: u32,
    px_h: u32,
    data: []const u8,
    format: ImageFormat = .png,
    /// The file it came from (its name only).
    source: []const u8 = "",
    /// Its mean colour, standing for it where one colour must.
    tint: art_.Color = .{ .r = 160, .g = 160, .b = 150 },
    /// Linked (a part in a project, the owner, 2026-12-04): its file,
    /// relative to the part's folder, and that file's SHA-256 (hex). Its
    /// bytes are then not written into the part, but read from the file
    /// on opening and used only while it matches (`linked.zig`). Empty:
    /// embedded, its bytes in the part.
    path: []const u8 = "",
    sha256: []const u8 = "",

    /// As written to a file: a linked image without its bytes.
    pub fn forSaving(f: ImageFile) ImageFile {
        var v = f;
        if (v.path.len > 0) v.data = &.{};
        return v;
    }
};

/// A 3D part read for reference (a STEP file): shown in 3D views and,
/// later, picked by face and projected into 2D views, but never changed or
/// written out by Graven (the owner, 2026-11-30: no 3D design). The file
/// stays where it is, outside the document: its path is kept, relative to
/// the document's folder (or absolute), and what is made from it (its
/// mesh) is made again when it is opened. Blueprint "3D reference parts".
pub const Reference3d = struct {
    id: ObjectId = .none,
    name: []const u8,
    /// Its file, relative to the document's folder, or absolute.
    path: []const u8,
    /// Which of the file's axes points up, out of the panel it stands on
    /// (many tools model with y up).
    up: Up3d = .z,
    /// Its colour where it is shown.
    colour: art_.Color = .{ .r = 0xee, .g = 0xec, .b = 0xe6 },
    /// The STEP file's bytes, carried in a self-contained part (the
    /// owner, 2026-12-05: STEP may be embedded there, so the part can be
    /// shared alone), and their SHA-256 (hex). Empty: the file at `path`.
    /// A part in a project never keeps them: brought into one, they are
    /// written into its `references/` folder and linked.
    data: []const u8 = "",
    sha256: []const u8 = "",
    /// The unit a mesh file's numbers are in (STL and 3MF from tools
    /// that don't say; STEP carries its own). Read-only references like
    /// STEP ones (the owner, 2026-12-06: STL and 3MF too).
    units: Units3d = .mm,
    /// Reference planes it carries (the owner, 2026-12-09), in its frame
    /// as placed: its footprint's centre at x = y = 0, its foot at z = 0,
    /// before a tile's turn. Every tile carrying it carries them.
    planes: []const RefPlane = &.{},
};

pub const Up3d = enum { z, y, x };

/// A generated object (the owner, 2026-12-06; blueprint "Extension
/// operations, generated UI and MCP"): what an extension's operation made,
/// placed in a space. It stays a parameterised object, a level of its own
/// as a polygon is, never loose elements in the space: what is kept is the
/// extension, its operation and the arguments (JSON, the operation's
/// input schema's shape); the geometry is made from them again (cached,
/// never saved). Its 2D form on the canvas is its solid seen from above;
/// the space's 3D viewport shows the solid. Explode is how its geometry
/// is edited directly.
pub const Generated = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    /// The extension that makes it (a built-in one's name, for now).
    extension: []const u8,
    /// The operation it ran, by its declared name.
    operation: []const u8,
    /// The operation's arguments, as JSON.
    args: []const u8,
    /// Where its origin (the result's own origin) sits in the space, mm.
    at: geom.Point = .{ .x = 0, .y = 0 },

        pub const named_on_core = true;
};

/// A 3D model (a `Reference3d`, read from its STEP file) placed in a
/// space (Mnemopyx, 2026-12-16: STEP models imported into the Browser's
/// 3D models, placed on a canvas, seen in its 2D and 3D views): drawn
/// from above in 2D, as its mesh in 3D. Read-only: only where it stands
/// and how far it is turned change.
pub const PlacedModel = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    /// The 3D reference it shows.
    reference: ObjectId,
    /// (Its position, `Model.placeOf`:) Where the centre of its footprint (seen from above) stands, mm in
    /// the space; it stands on the space's plane.
    /// How far it is turned about the up axis, degrees counter-clockwise.
    turn: f64 = 0,
    /// Its footprint's size unturned (x, y), mm, as its file was last
    /// read: only for its extent (`bounds`), which a Graven that does not
    /// know this kind draws; 0 before it was read.
    foot: [2]f64 = .{ 0, 0 },


    /// Its footprint's box in the space, turned.
    pub fn bounds(p: PlacedModel, at: geom.Point) geom.Box {
        const r = p.turn * std.math.pi / 180.0;
        const c = @abs(@cos(r));
        const s = @abs(@sin(r));
        const hw = (p.foot[0] * c + p.foot[1] * s) / 2;
        const hh = (p.foot[0] * s + p.foot[1] * c) / 2;
        return .{ .x0 = at.x - hw, .y0 = at.y - hh, .x1 = at.x + hw, .y1 = at.y + hh };
    }

        pub const named_on_core = true;

    /// Its position is on core (`logic.places`, `Model.posOf`).
    pub const placed_on_core = true;
};

/// A sketch's profiles (its faces, as `FabSource.sketch` takes them) on
/// a plane in a space, projected into the space's 3D objects (the owner,
/// 2026-12-08): each profile travels against the plane's normal (as light
/// through the sketch from its front) until it meets an object's shell,
/// then goes on as `mode` says.
pub const Projection = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    sketch: ObjectId,
    /// The plane in the space: its origin, its x direction and its normal
    /// (mm; unit vectors, square to each other). The sketch's y is
    /// normal × x.
    origin: [3]f64 = .{ 0, 0, 0 },
    x: [3]f64 = .{ 1, 0, 0 },
    normal: [3]f64 = .{ 0, 0, 1 },
    mode: ProjectionMode = .through,
    /// first_hit: the pocket's depth from where it meets the first shell
    /// (null: through that first piece); follow: how far from the contact
    /// patch along the surface's normal (needed).
    depth: ?f64 = null,
    /// follow: built out from the surface instead of pocketed.
    raise: bool = false,
    /// through: the objects it passes through (empty: every one).
    targets: []const ObjectId = &.{},
    /// What it removes (or builds) kept as geometry of its own, in this
    /// colour or material; null: dropped.
    keep: ?FabColour = null,

        pub const named_on_core = true;
};

/// A reference plane in a space's 3D (the owner, 2026-12-09: "These
/// have an origin and x, y axes in 3D space. They may be used as source
/// planes for projection, cut planes to be used as external geometry in
/// sketches, other uses later"): its origin (mm) and its x and y
/// directions (unit, square to each other); its normal is x × y.
pub const RefPlane = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    name: []const u8 = "",
    origin: [3]f64 = .{ 0, 0, 0 },
    x: [3]f64 = .{ 1, 0, 0 },
    y: [3]f64 = .{ 0, 1, 0 },
    /// Half its side as drawn, mm: how big it shows, nothing more.
    size: f64 = 15,
    pub fn normal(p: RefPlane) [3]f64 {
        return .{ p.x[1] * p.y[2] - p.x[2] * p.y[1], p.x[2] * p.y[0] - p.x[0] * p.y[2], p.x[0] * p.y[1] - p.x[1] * p.y[0] };
    }
};

pub const ProjectionMode = enum {
    /// A pocket from the first shell it meets, `depth` deep.
    first_hit,
    /// On through the chosen objects, cut out, until one not chosen.
    through,
    /// Through the first two shells it crosses only: one wall.
    single_wall,
    /// Turned at the first shell to its surface's normal: the contact
    /// patch pocketed (or built out) `depth` along it.
    follow,
};

/// A mesh file's unit.
pub const Units3d = enum {
    mm,
    cm,
    m,
    inch,
    pub fn mm_per(u: Units3d) f64 {
        return switch (u) {
            .mm => 1,
            .cm => 10,
            .m => 1000,
            .inch => 25.4,
        };
    }
};

/// A 3D reference a prototype's tiles of one size carry: each such tile
/// shows it centred on the tile, standing on its panel, turned `turn`
/// degrees about the vertical (a 2 u keycap stood on end for a 1 × 2 u
/// tile). The first step from tiles to 3D geometry (the owner,
/// 2026-12-01).
pub const TileSolid = struct {
    /// The tile size it is for, u.
    w: f64 = 1,
    h: f64 = 1,
    reference: ObjectId = .none,
    turn: f64 = 0,
    /// Its tracks set on planes of the reference (the owner, 2026-12-09:
    /// a tile's 2D track slots need 3D ones, on reference planes on the
    /// 3D tile, their text projected onto its faces).
    slots: []const PlaneSlot = &.{},
};

/// A prototype's track set on a reference plane of a 3D reference (one
/// tile size's): its text laid out on the plane, then projected against
/// the plane's normal onto the reference's surface.
pub const PlaneSlot = struct {
    /// The prototype's track (`TileTrack.id`).
    track: ObjectId = .none,
    /// A plane of the tile size's 3D reference (`Reference3d.planes`): the
    /// tile's face centre is at its origin (the owner, 2026-12-09: the
    /// plane's origin on the normal from the face's centre, the plane the
    /// reference), the track keeping its place on the face.
    plane: ObjectId = .none,
    /// Its text centred on the plane's origin instead (the plane the
    /// reference: a front plane, where the face's layout does not reach).
    centred: bool = false,
};

pub const Image = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    /// (Its position, `Model.placeOf`:) Its bottom-left corner, mm in the space.
    /// Its size, mm.
    w: f64,
    h: f64,
    /// Its object origin on its box.
    holds: OriginPoint = .{},
    /// Its pixels.
    px_w: u32,
    px_h: u32,
    /// The image file's bytes, and their format.
    data: []const u8,
    format: ImageFormat = .png,
    /// Linked: its file (relative to the part's folder) and SHA-256 (hex),
    /// its bytes not written into the part (as `ImageFile`'s).
    path: []const u8 = "",
    sha256: []const u8 = "",


    /// As written to a file: a linked image without its bytes.
    pub fn forSaving(i: Image) Image {
        var v = i;
        if (v.path.len > 0) v.data = &.{};
        return v;
    }

    /// Its box, at `at` (its position).
    pub fn box(i: Image, at: geom.Point) geom.Box {
        return .{ .x0 = at.x, .y0 = at.y, .x1 = at.x + i.w, .y1 = at.y + i.h };
    }

    /// Its effective resolution, pixels per inch across.
    pub fn dpi(i: Image) f64 {
        return @as(f64, @floatFromInt(i.px_w)) / (i.w / 25.4);
    }

        pub const named_on_core = true;

    /// Its position is on core (`logic.places`, `Model.posOf`).
    pub const placed_on_core = true;
};

/// How a figure's placement is bordered: a box round its ink at the
/// margin, or a wrap (`geom.wrap`) of lines and arcs no tighter than
/// `radius` round its ink at the margin, made by Apply and kept: `path`,
/// mm with the ink's bottom left at the origin, made at ink width
/// `made_w` (scaled with the placement since).
pub const BorderKind = enum { box, dubins };
pub const FigureBorder = struct {
    kind: BorderKind = .box,
    radius: f64 = 3,
    path: geom.Region = .{ .wires = &.{} },
    made_w: f64 = 0,

    /// The wrap's bounds as multiples of the ink's width, about the ink's
    /// bottom left; null for a box (or a wrap not made).
    pub fn fractions(b: FigureBorder) ?geom.Box {
        if (b.kind != .dubins or !(b.made_w > 0) or b.path.wires.len == 0) return null;
        const pb = b.path.bounds();
        return .{ .x0 = pb.x0 / b.made_w, .y0 = pb.y0 / b.made_w, .x1 = pb.x1 / b.made_w, .y1 = pb.y1 / b.made_w };
    }

    /// The border round ink box `ink` at `margin`, in `ink`'s frame.
    pub fn outline(b: FigureBorder, a: std.mem.Allocator, ink: geom.Box, margin: f64) std.mem.Allocator.Error!geom.Region {
        if (b.fractions() == null) {
            const g = margin;
            const pts = [_]geom.Point{ .{ .x = ink.x0 - g, .y = ink.y0 - g }, .{ .x = ink.x1 + g, .y = ink.y0 - g }, .{ .x = ink.x1 + g, .y = ink.y1 + g }, .{ .x = ink.x0 - g, .y = ink.y1 + g } };
            const segs = try a.alloc(geom.Segment, 4);
            for (segs, 0..) |*sg, i| sg.* = .{ .line = .{ pts[i], pts[(i + 1) % 4] } };
            const cs = try a.alloc(geom.Wire, 1);
            cs[0] = .{ .segments = segs };
            return .{ .wires = cs };
        }
        const k = ink.width() / b.made_w;
        return b.path.transformed(a, geom.Affine.scale(k).then(geom.Affine.translate(ink.x0, ink.y0))) catch |e| switch (e) {
            else => return error.OutOfMemory,
        };
    }
};

/// A figure placed in a space: which figure, where its ink is and how big
/// (its proportions the figure's), and its boundary, a box round the ink
/// at a margin: what is selected, moved and resized, and what content
/// will keep clear of.
pub const FigurePlace = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    /// The figure's id.
    figure: ObjectId,
    /// (Its position, `Model.placeOf`:) Its ink's bottom-left corner, mm in the space.
    /// Its ink's size, mm.
    w: f64,
    h: f64,
    /// The boundary's distance outside the ink, mm.
    margin: f64 = default_figure_margin,
    /// Its object origin on its boundary.
    holds: OriginPoint = .{},
    border: FigureBorder = .{},


    /// Its ink's box.
    pub fn inkBox(f: FigurePlace, at: geom.Point) geom.Box {
        return .{ .x0 = at.x, .y0 = at.y, .x1 = at.x + f.w, .y1 = at.y + f.h };
    }
    /// Its boundary's box: the ink's box grown by the margin, or its
    /// wrap's bounds.
    pub fn box(f: FigurePlace, at: geom.Point) geom.Box {
        if (f.border.fractions()) |fr| return .{ .x0 = at.x + fr.x0 * f.w, .y0 = at.y + fr.y0 * f.w, .x1 = at.x + fr.x1 * f.w, .y1 = at.y + fr.y1 * f.w };
        const g = f.margin;
        return .{ .x0 = at.x - g, .y0 = at.y - g, .x1 = at.x + f.w + g, .y1 = at.y + f.h + g };
    }

        pub const named_on_core = true;

    /// Its position is on core (`logic.places`, `Model.posOf`).
    pub const placed_on_core = true;
};

/// A new placement's margin, mm.
pub const default_figure_margin = 1.0;

/// The tolerance a figure's strokes are made to, mm.
pub const figure_tolerance = 0.002;

/// A layer the checks flag, and why.
pub const LayerIssue = struct {
    space: usize,
    layer: usize,
    kind: enum {
        /// Opacity or blending on a layer whose process ignores them
        /// (engrave, cut, mill).
        blend_ignored,
        /// An image printed at under `min_print_dpi`.
        low_resolution,
    },
    /// For `low_resolution`: the image, by index in the space.
    image: ?usize = null,
};

/// The least resolution an image is printed at without a flag.
pub const min_print_dpi = 150.0;

/// An inset (formerly a placed view): a live, read-only window onto
/// another space (its source), placed in this one at a scale, like a
/// detail inset in an atlas. The op log's actions on it keep their old
/// names (`addView`, `moveView`, `setViewScale`, `removeView`). What changes in the source shows in the
/// view at once; nothing in it can be picked or edited through the view.
/// A frame used this way many times is a symbol.
pub const Inset = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    /// The space it shows (see `Model.spaceIndex`).
    source: ObjectId,
    /// (Its position, `Model.placeOf`:) Where the source point `look.x0, look.y0` (the window's corner)
    /// lands in this space, mm.
    /// Host mm per source mm.
    scale: f64 = 1,
    /// The part of the source it shows, in the source's coordinates; null
    /// shows the source's boundary, or all its content when it has none.
    window: ?geom.Box = null,


    /// Where source point `q` lands in the host, given the window's corner
    /// `corner`, the inset at `at` (its position).
    pub fn toHost(v: Inset, at: geom.Point, corner: geom.Point, q: geom.Point) geom.Point {
        return .{ .x = at.x + (q.x - corner.x) * v.scale, .y = at.y + (q.y - corner.y) * v.scale };
    }

        pub const named_on_core = true;

    /// Its position is on core (`logic.places`, `Model.posOf`).
    pub const placed_on_core = true;
};

/// Where an object is: a panel, or one of a panel's labels, tracks
/// (regions) or line art, by index. Indices change as objects come and go;
/// hold an `ObjectId` and find it with `Model.locate`.
pub const Member = union(enum) {
    panel: usize,
    region: struct { parent: Parent, index: usize },
    art: struct { panel: usize, index: usize },
};

/// A selection group: objects and groups of one space, treated as one.
/// Groups nest: a member may be another group of the same space.
pub const Group = struct {
    id: ObjectId,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    members: std.ArrayList(ObjectId) = .empty,

        pub const named_on_core = true;
};

/// What a grid's instances are, as made: a part (a key, drawn as its
/// prototype draws it), a hole (its prototype's outline cut through the
/// panel: the prototype with inside and outside swapped), or a legend (only
/// its prototype's tracks and their text).
pub const GridRole = enum { part, hole, legend };

/// One kind of thing a grid stamps at its points: a prototype, as what,
/// at what size and where from the point. Every instance of a stamp shares
/// its size, so changing it changes them all.
pub const Stamp = struct {
    id: ObjectId = .none,
    name: []const u8,
    prototype: PrototypeId,
    role: GridRole = .part,
    /// The box an instance on one point takes, mm. An instance spanning
    /// more points grows by the pitch for each point more.
    w: f64,
    h: f64,
    /// From the point (or the middle of the points spanned) to the box's
    /// centre, mm.
    offset: geom.Point = .{ .x = 0, .y = 0 },
    /// A sketch its instances are drawn from (by ID), solved for each
    /// instance's box: its `w` and `h` parameters take the box's size, and
    /// `params` its others. The sketch is the shape's prototype; each
    /// instance is it with its parameters resolved. `.none`: drawn by the
    /// stamp's prototype.
    sketch: ObjectId = .none,
    params: []const TileParam = &.{},
    /// Its own transform (the owner, 2026-11-29): rotate, skew, scale about
    /// each instance's centre (or `pivot` from it), its shape kept as made.
    xf: geom.Transform = .{},
    /// What its own transform turns about, from each instance's centre, mm
    /// (the owner, 2026-11-29: the centre unless another point is chosen).
    pivot: geom.Point = .{ .x = 0, .y = 0 },
    /// Whether its instances turn with their grid: a polar grid's column,
    /// a grid fill's pattern (`Model.gridTurn`), before its own transform.
    turn: bool = true,
};

/// A prototype whose tiles are placed on a panel by themselves (the owner,
/// 2026-12-09: a hole, the art round it and its label move together, the
/// panel the tile's substrate and container). Its drawing comes from a
/// sketch of its own, live: that sketch's cutout fills cut the host
/// panel, and the rest of its drawing is ink printed on it, as the
/// panel's own sketch ink is (`PanelArt.tile`). Its tracks are set on the
/// host panel with the panel's text.
pub const OnPanel = struct {
    /// The sketch its tiles are drawn from (by ID), its origin at each
    /// tile's place; `.none` for none.
    sketch: ObjectId = .none,
    /// Line art of its own (a group's art made a tile: holes as cutouts,
    /// ink), its `at` from each tile's place.
    art: []const PanelArt = &.{},
    /// Its tiles' box from their place, mm: the face its tracks are in.
    box: geom.Box,
};

/// A tile placed on a panel by itself (see `OnPanel`).
pub const PanelTile = struct {
    tile: TileId,
    /// Where its prototype's sketch origin sits, mm in the panel frame.
    at: geom.Point,
};

/// A tile made from a stamp and bound to a grid point: it sits where the
/// point is, and follows it. Spanning more than one point, it sits at
/// their middle. Left behind when its grid lost the point, it keeps its
/// place (`loose`) and is no longer bound.
pub const GridInstance = struct {
    tile: TileId,
    stamp: ObjectId,
    col: u32,
    row: u32,
    cols: u32 = 1,
    rows: u32 = 1,
    /// Its box's centre, mm in the panel frame, once unbound.
    loose: ?geom.Point = null,
};

/// How a Cartesian grid's points lie: counts, spacing and stretch.
pub const GridShape = struct {
    cols: u32,
    rows: u32,
    /// Between points, mm, before stretching.
    pitch_x: f64,
    pitch_y: f64,
    /// Scales the spacing, so the whole grid stretches.
    stretch_x: f64 = 1,
    stretch_y: f64 = 1,
    /// A polar grid (a polar array): its columns run round a centre (the
    /// grid's origin) and its rows are rings out from it. Then the step
    /// across (`stepX`) is the angle between columns, degrees, clockwise,
    /// and the step down (`stepY`) the distance between rings, mm. Null: a
    /// Cartesian grid.
    polar: ?Polar = null,
    /// A grid fill's (see `Model.fillFrame`): its points are a
    /// tessellation's corners inside its area, named by the pattern (an
    /// instance's `col` and `row` are the corner's bind point,
    /// `geometry.Tessellation.nodeRef`), not counted out in columns and
    /// rows; its steps are the side of its tiles.
    fill: bool = false,

    pub const Polar = struct {
        /// The first ring's radius (row 0), mm.
        radius: f64,
        /// Column 0's direction, degrees (90: straight up).
        start: f64 = 90,
    };

    pub fn stepX(g: GridShape) f64 {
        return g.pitch_x * g.stretch_x;
    }

    pub fn stepY(g: GridShape) f64 {
        return g.pitch_y * g.stretch_y;
    }
};

/// A Cartesian grid on a panel: construction lines through its points
/// (columns left to right, rows top to bottom from `origin`), adding and
/// removing points as its counts change. Instances of its stamps are
/// bound to its points. A grid may follow another (`link`), on this panel
/// or another part: it then takes that grid's shape, so the two keep in
/// step (keys over the holes they come through).
pub const Grid = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    default_name: bool = false,
    /// Point (0, 0), the top-left one, mm in the panel frame.
    origin: geom.Point,
    shape: GridShape,
    /// The grid whose shape it takes, if any.
    link: ObjectId = .none,
    /// An array: the sketch whose geometry gives its points (the middles of
    /// its cells), and that geometry's parts by ID. Its origin and spacing
    /// come from that sketch as solved, where its first view in the space
    /// puts it; its counts are its own (`shape.cols`, `shape.rows`).
    sketch: ObjectId = .none,
    array: ?sketch_.arrays.Refs = null,
    /// An array drawn on a canvas, frame or panel (the owner, 2026-12-01:
    /// a container with construction lines and points of its own, in no
    /// sketch): its construction geometry and constraints, the array
    /// object `object` in it, solved on the same constraint library as a
    /// sketch. `at`: where its origin is, in the parent's frame.
    construction: ?sketch_.Sketch = null,
    at: geom.Point = .{ .x = 0, .y = 0 },
    /// The array object (a composite in that sketch) whose parts it
    /// reads: found by its group, so it survives the object being made
    /// again. Older documents name the parts by `array` instead.
    object: ?sketch_.GroupId = null,
    /// A grid fill (`Model.fillFrame`): its points the corners of the
    /// tessellation `object` inside its area. Made and dropped with it
    /// (`Model.syncGridFills`).
    fill: bool = false,
    stamps: std.ArrayList(Stamp) = .empty,
    instances: std.ArrayList(GridInstance) = .empty,

        pub const named_on_core = true;
};

/// A fold across a panel (plan 8): a straight line, upright at `at` mm
/// from its left edge or level at `at` mm from its bottom, and the hinge's
/// gap there, mm (0: a paper fold; 3 to 5 mm between a board's leaves).
pub const Fold = struct {
    at: f64,
    upright: bool = true,
    gap: f64 = 0,

    /// The hinge's band on a `w` × `h` panel, panel frame (empty at no
    /// gap: the line itself).
    pub fn band(f: Fold, w: f64, h: f64) geom.Box {
        const g = f.gap / 2;
        return if (f.upright) .{ .x0 = f.at - g, .x1 = f.at + g, .y0 = 0, .y1 = h } else .{ .x0 = 0, .x1 = w, .y0 = f.at - g, .y1 = f.at + g };
    }

    /// Folds for the usual boards: one across the middle (upright or
    /// level), or a quad-fold's cross.
    pub const Preset = enum { none, bifold_upright, bifold_level, quad };
    pub fn preset(a: Allocator, p: Preset, w: f64, h: f64, gap: f64) Allocator.Error![]const Fold {
        return switch (p) {
            .none => &.{},
            .bifold_upright => a.dupe(Fold, &.{.{ .at = w / 2, .upright = true, .gap = gap }}),
            .bifold_level => a.dupe(Fold, &.{.{ .at = h / 2, .upright = false, .gap = gap }}),
            .quad => a.dupe(Fold, &.{ .{ .at = w / 2, .upright = true, .gap = gap }, .{ .at = h / 2, .upright = false, .gap = gap } }),
        };
    }
};

/// A `w` × `h` panel's leaves between `folds` (panel frame), left to
/// right then top to bottom; one leaf, the whole panel, without folds.
pub fn leavesOf(a: Allocator, folds: []const Fold, w: f64, h: f64) Allocator.Error![]const geom.Box {
    var xs: std.ArrayList(Fold) = .empty;
    var ys: std.ArrayList(Fold) = .empty;
    for (folds) |f| {
        if (f.at <= 0 or f.at >= (if (f.upright) w else h)) continue;
        try (if (f.upright) &xs else &ys).append(a, f);
    }
    const lt = struct {
        fn f(_: void, x: Fold, y: Fold) bool {
            return x.at < y.at;
        }
    }.f;
    std.mem.sort(Fold, xs.items, {}, lt);
    std.mem.sort(Fold, ys.items, {}, lt);
    var out: std.ArrayList(geom.Box) = .empty;
    // Rows from the top.
    var r: usize = ys.items.len + 1;
    while (r > 0) {
        r -= 1;
        const y0 = if (r == 0) 0 else ys.items[r - 1].at + ys.items[r - 1].gap / 2;
        const y1 = if (r == ys.items.len) h else ys.items[r].at - ys.items[r].gap / 2;
        for (0..xs.items.len + 1) |c| {
            const x0 = if (c == 0) 0 else xs.items[c - 1].at + xs.items[c - 1].gap / 2;
            const x1 = if (c == xs.items.len) w else xs.items[c].at - xs.items[c].gap / 2;
            if (x1 > x0 and y1 > y0) try out.append(a, .{ .x0 = x0, .x1 = x1, .y0 = y0, .y1 = y1 });
        }
    }
    return out.items;
}

pub const Panel = struct {
    id: ObjectId = .none,
    /// Fields a newer Graven wrote that this one does not know, kept as
    /// they were read and written back (docs/data-model.md,
    /// Compatibility).
    unknown_fields: []const KeptField = &.{},
    /// True while the name is one the app gave it (Panel 1), not the user.
    default_name: bool = false,
    /// The space (the canvas, or a frame) the panel lives in (see
    /// `Model.spaceOf`); its origin is in that space's coordinates.
    /// `.none` for a panel of a worksheet, which has no spaces.
    space: ObjectId = .none,
    /// Outline size, mm; the frame's origin is the bottom-left corner.
    w: f64,
    h: f64,
    regions: std.ArrayList(TileRegion) = .empty,
    /// Tables set straight on it (plan 4).
    tables: std.ArrayList(CanvasTable) = .empty,
    /// Line art placed on the panel, drawn over its tracks.
    art: std.ArrayList(PanelArt) = .empty,
    /// Ink keep-out bands inside the panel's edges, mm: its ink area is the
    /// outline less these. 5 mm on each side until the user sets them.
    margins: Sides = .all(5),
    /// Its object origin on its outline.
    holds: OriginPoint = .{},
    default_margins: bool = true,
    /// The closed path its outline was made from (Make panel), in the
    /// panel frame, its box from (0, 0) to (w, h); none for a rectangle.
    edge: ?PanelArt = null,
    /// The sketch whose outlines it is made from (see
    /// `Model.makeSketchPanel`), and where that sketch's origin sits in the
    /// space; `.none` for a panel of another kind. Its edge follows the
    /// sketch.
    sketch: ObjectId = .none,
    sketch_at: geom.Point = .{ .x = 0, .y = 0 },
    /// Which of its sketch's drawings the panel carries (its ink, its
    /// cutouts); `.none`: the sketch's first.
    drawing: ObjectId = .none,
    /// Cuts by nesting, counting the outlines inward: between an odd and
    /// the even one inside it is cut, so inside a hole is an island, and so
    /// on. Without islands only the holes in the outermost outline are cut.
    islands: bool = true,
    /// Where it folds (plan 8, the owner 2026-12-06: folds are design):
    /// straight lines across it, each a hinge. A folding board is its
    /// leaves, the areas between folds less half of each hinge's gap.
    folds: []const Fold = &.{},
    /// Tiles placed on it by themselves (panel tiles, the owner
    /// 2026-12-09), each at a point of its own: see `PanelTile`.
    tiles: std.ArrayList(PanelTile) = .empty,
    /// Its grids, whose instances are tiles bound to their points.
    grids: std.ArrayList(Grid) = .empty,
    /// How it is made: its stack of layer operations (see `Fab`).
    fab: Fab = .{},
    /// A shaped container's own construction (the owner, 2026-12-02): an
    /// enclosed library object (rectangle, round-rect, circle, ellipse)
    /// or a regular polygon, `object` in it, with construction of its own
    /// in no sketch (as an array's), its origin at `sketch_at` in the
    /// space. Its parameters drive the outline (`syncSketchPanel`). Null
    /// for a sketch's panel, or an older document's line-art edge.
    construction: ?sketch_.Sketch = null,
    object: ?sketch_.GroupId = null,
    /// Whether a manufacturing process cares about its outline (Promote
    /// to panel): a panel, a part a plan can make. A shape not promoted
    /// is a container only, like the canvas's tracks never manufactured.
    /// Older documents' panels are all promoted.
    promoted: bool = true,
    /// The panel a shape was drawn on (`.none`: straight on its space).
    /// It moves with that panel, and that panel's tracks flow round it.
    holder: ObjectId = .none,
    /// Keep-out (the owner, 2026-12-02: wrap is on the pushing object):
    /// how the text and tiles of the tracks around it, not in it, flow
    /// round it: not at all, round its bounds, or round its outline
    /// (`.ink`), at `clearance` mm. Only text and tiles move for it.
    wrap: Wrap = .none,
    clearance: f64 = 1,


    /// The panel's outline on the worksheet.
    /// Its box, its frame's origin at `origin` (its position,
    /// `Model.posOf`).
    pub fn box(p: Panel, origin: geom.Point) geom.Box {
        return .{ .x0 = origin.x, .y0 = origin.y, .x1 = origin.x + p.w, .y1 = origin.y + p.h };
    }

    /// Where the panel's ink may go, on the worksheet.
    pub fn inkArea(p: Panel, origin: geom.Point) geom.Box {
        return p.margins.inset(p.box(origin));
    }

        pub const named_on_core = true;

    /// Its position is on core (`logic.places`, `Model.posOf`).
    pub const placed_on_core = true;
};

/// A part as made: a base of some thickness and a stack of layer
/// operations, applied in order. Each layer takes geometry from the part by
/// a rule and sweeps it from a plane up or down, adding solid in a colour
/// or cutting it away. An add takes its volume from earlier solids of other
/// colours, so the result is one solid per colour, none overlapping: what a
/// multi-colour slicer wants.
pub const Fab = struct {
    /// The base's thickness, mm: the base's top is this far above its
    /// bottom (z = 0).
    thickness: f64 = 2,
    layers: []const FabLayer = &.{},
    /// Edges rounded or bevelled once its layers are made (Part Design's
    /// fillet and chamfer, 2026-12-07): every edge round a face of its
    /// solid. OCCT makes them (the 3D views, STEP, glTF, OBJ); the 2D
    /// slabs a plan makes (3MF, its checks) do not hold them yet.
    edges: []const FabEdges = &.{},
    /// The process profile it is made with (one of `Model.processes`),
    /// which the manufacture stage checks the design against; none until
    /// one is chosen. Layout does not limit by it.
    process: ObjectId = .none,
};

/// A process profile the document keeps: its ID, and the profile.
pub const Process = struct {
    id: ObjectId = .none,
    profile: process.Profile,
};

pub const FabLayer = struct {
    name: []const u8,
    source: FabSource,
    /// The plane it starts from: a surface of the base, plus `offset` mm.
    surface: enum { base_bottom, base_top } = .base_top,
    offset: f64 = 0,
    /// The face it starts from instead, where it is set (a pad or pocket
    /// from a sketch on a face: Part Design's workflow, the owner,
    /// 2026-12-03), plus `offset` mm.
    on: ?FabFace = null,
    dir: enum { up, down } = .down,
    /// How far it reaches from its plane, mm; null: through the whole part.
    depth: ?f64 = null,
    op: FabOp,
};

/// The part's geometry a layer takes.
pub const FabSource = union(enum) {
    /// The part's outline, without its holes.
    edge,
    /// Its holes: hole tiles and cutouts, each its own outline.
    cutouts,
    /// Its grid parts (instances made as parts), each its own outline.
    parts,
    /// Its text: the labels in tiles' tracks of this name, or every label
    /// (runs in its tracks too) when empty.
    text: []const u8,
    /// Its line art's stroked ink: a drawing's strokes (connections
    /// included) and line art's edges, each the exact area its pen covers
    /// (`art.inkRegions`); of the art of this name (a drawing's, a
    /// figure's), or all of it when empty. Cutouts are not ink.
    ink: []const u8,
    /// Its line art's fills (solid or hatched, not cutouts): the regions
    /// they fill, of the art of this name, or all of it when empty.
    fills: []const u8,
    /// A sketch's closed profiles (its output geometry chained, filled
    /// even-odd), the sketch's origin at the part's: a sketch on one of
    /// its faces (`SketchItem.support`), padded or pocketed.
    sketch: ObjectId,
};

/// A face of a part's solid as its design makes it: the top or bottom
/// of its base (the pad of its outline, `Fab.thickness` deep), or of one
/// of its layers (the plane where that layer ends). Every face is flat
/// and level: a part is made of prisms.
pub const FabFace = struct {
    /// The layer whose end it is (its index in the stack); null: the base.
    layer: ?u32 = null,
    top: bool = true,
};

/// Every edge round a face of a part's solid, filleted (rounded to
/// `size` mm radius) or chamfered (bevelled `size` mm back along both
/// faces).
pub const FabEdges = struct {
    name: []const u8,
    face: FabFace = .{},
    kind: enum { fillet, chamfer } = .fillet,
    size: f64 = 1,
};

/// What a sketch is drawn on (Part Design's "sketch on a face", the
/// owner, 2026-12-03): a face of a panel's solid. Its origin is the
/// panel's (the panel's own frame), its plane the face's.
pub const SketchSupport = struct {
    panel: ObjectId = .none,
    face: FabFace = .{},
};

pub const FabOp = union(enum) {
    /// Solid, in a colour (or material) of this name.
    add: FabColour,
    /// Cut away from every solid made so far.
    subtract,
    /// Cut away, then filled in this colour: a subtract and an add of the
    /// same geometry and extent.
    inlay: FabColour,
};

pub const FabColour = struct { name: []const u8, color: art_.Color, look: Look = .{} };

/// How a colour's surface shows in a 3D view (a filament's finish, the
/// owner, 2026-12-08): `gloss` 0 (matte) to 1 (silk, glossy) sets the
/// highlight's strength and tightness; `metallic` 0 to 1 tints it with the
/// colour and dims the diffuse light, as a metal's.
pub const Look = struct {
    gloss: f32 = 0.35,
    metallic: f32 = 0,
};

/// A standard paper size, portrait (w <= h), mm.
pub const Paper = struct {
    name: []const u8,
    w: f64,
    h: f64,
};

/// ISO 216 A sizes and ANSI/ASME Y14.1 sizes (1 in = 25.4 mm exactly).
pub const papers = [_]Paper{
    .{ .name = "A4", .w = 210, .h = 297 },
    .{ .name = "A3", .w = 297, .h = 420 },
    .{ .name = "A2", .w = 420, .h = 594 },
    .{ .name = "A1", .w = 594, .h = 841 },
    .{ .name = "A0", .w = 841, .h = 1189 },
    .{ .name = "ANSI A (letter)", .w = 215.9, .h = 279.4 },
    .{ .name = "ANSI B (tabloid)", .w = 279.4, .h = 431.8 },
    .{ .name = "ANSI C", .w = 431.8, .h = 558.8 },
    .{ .name = "ANSI D", .w = 558.8, .h = 863.6 },
    .{ .name = "ANSI E", .w = 863.6, .h = 1117.6 },
};

pub const Orientation = enum { landscape, portrait };

/// Where rulers and shown coordinates put zero, and which way they count.
pub const RulerOrigin = enum {
    bottom_left,
    top_left,
    bottom_right,
    top_right,

    pub fn fromRight(o: RulerOrigin) bool {
        return o == .bottom_right or o == .top_right;
    }

    pub fn fromTop(o: RulerOrigin) bool {
        return o == .top_left or o == .top_right;
    }
};

/// The units a context shows and takes values in. Values are stored in mm
/// as doubles whatever the units; units convert only at display and entry
/// (1 in = 25.4 mm exactly).
pub const Units = enum {
    mm,
    inch,
    /// A thousandth of an inch, 25.4 µm.
    mil,

    pub fn perMm(u: Units) f64 {
        return switch (u) {
            .mm => 1,
            .inch => 1.0 / 25.4,
            .mil => 1000.0 / 25.4,
        };
    }

    pub fn symbol(u: Units) []const u8 {
        return switch (u) {
            .mm => "mm",
            .inch => "in",
            .mil => "mil",
        };
    }
};

/// The worksheet: paper in drawing units, holding panels. Its frame's
/// origin is the sheet's bottom-left corner, y up.
pub const Sheet = struct {
    /// A short description for reference; the app's "Worksheet 1" until
    /// the user names it.
    name: []const u8 = "Worksheet 1",
    default_name: bool = true,
    /// Index into `papers`, or null for a custom size.
    paper: ?usize = 2,
    orientation: Orientation = .landscape,
    /// Sheet size, mm. For a standard paper it follows from the paper and
    /// orientation; A2 landscape until the user picks another.
    w: f64 = 594,
    h: f64 = 420,
    /// True while the size is the app's default.
    default_size: bool = true,
    /// Ink keep-out bands along the sheet's edges, mm. Panels may reach
    /// into them; ink inside a panel may not. ISO 5457's drawing-sheet
    /// margins (20 mm on the binding side, 10 mm elsewhere) until the user
    /// sets their own.
    margins: Sides = .{ .left = 20, .right = 10, .top = 10, .bottom = 10 },
    default_margins: bool = true,
    /// The worksheet's display and entry units; mm until the user picks.
    units: Units = .mm,
    default_units: bool = true,
    /// The corner the rulers and shown coordinates count from: bottom-left
    /// (the worksheet frame, y up) until the user picks; a right-hand
    /// origin suits right-to-left page design such as Hebrew. Stored
    /// positions are always in the worksheet frame.
    ruler_origin: RulerOrigin = .bottom_left,
    default_ruler_origin: bool = true,

    pub fn box(s: Sheet) geom.Box {
        return .{ .x0 = 0, .y0 = 0, .x1 = s.w, .y1 = s.h };
    }

    /// A worksheet point as the rulers count it, mm: from the ruler origin,
    /// increasing away from it.
    pub fn toRuler(s: Sheet, p: geom.Point) geom.Point {
        return .{
            .x = if (s.ruler_origin.fromRight()) s.w - p.x else p.x,
            .y = if (s.ruler_origin.fromTop()) s.h - p.y else p.y,
        };
    }

    /// The inverse of `toRuler`.
    pub fn fromRuler(s: Sheet, r: geom.Point) geom.Point {
        return s.toRuler(r);
    }

    /// Where ink may go: the sheet less its margins.
    pub fn inkArea(s: Sheet) geom.Box {
        return s.margins.inset(s.box());
    }

    /// A standard paper in an orientation.
    pub fn standard(paper: usize, orientation: Orientation) Sheet {
        const p = papers[paper];
        return .{
            .paper = paper,
            .orientation = orientation,
            .w = if (orientation == .landscape) p.h else p.w,
            .h = if (orientation == .landscape) p.w else p.h,
            .default_size = false,
        };
    }

    /// A custom size; its orientation follows from its proportions.
    pub fn custom(w: f64, h: f64) Sheet {
        return .{ .paper = null, .orientation = if (w >= h) .landscape else .portrait, .w = w, .h = h, .default_size = false };
    }
};

/// A font as a document names it: by family and style, never by file, so
/// a document opens alike on any machine that has the font.
pub const FontName = struct {
    family: []const u8,
    style: []const u8 = "Regular",

    pub fn eql(a: FontName, b: FontName) bool {
        return std.ascii.eqlIgnoreCase(a.family, b.family) and std.ascii.eqlIgnoreCase(a.style, b.style);
    }
};

/// A face a text style sets in, for a role (see `Model.setStyleFace`).
pub const StyleFace = struct {
    role: []const u8,
    font: FontName,
};

/// A parameter a text style sets: for every object, or for objects of
/// one kind (see `glyphic.param`).
pub const StyleRule = struct {
    kind: ?glyphic.Kind = null,
    param: glyphic.Param,
    value: glyphic.Value,
};

/// A text style's size and base, as a new style is made with.
pub const StyleSize = struct {
    /// Cap height, mm.
    cap_height: f64 = 3,
    /// Sized by its em instead, mm (see `Model.setEmSize`).
    em_size: ?f64 = null,
    /// Baseline to baseline, in cap heights; null for its text face's
    /// ascender to descender.
    line_pitch: ?f64 = null,
    base: StyleId = .none,
};

/// A text style: a glyphic style context the document keeps (decided
/// 2026-11-16). Its faces by role and its rules are what glyphic's
/// context gets; what it does not set comes from its base, then from
/// glyphic's defaults. Its size is the text's cap height.
pub const TextStyle = struct {
    id: ObjectId = .none,
    base: StyleId = .none,
    cap_height: f64,
    em_size: ?f64 = null,
    line_pitch: ?f64 = null,
    faces: std.ArrayList(StyleFace) = .empty,
    rules: std.ArrayList(StyleRule) = .empty,

    /// Its font for `role`, if it sets one itself.
    pub fn face(st: TextStyle, role: []const u8) ?FontName {
        for (st.faces.items) |f| if (std.mem.eql(u8, f.role, role)) return f.font;
        return null;
    }

    pub const named_on_core = true;
};

/// Draws ready-made shape `kind` into the empty sketch `sk` (see
/// `Model.addShapeSketch`).
fn buildShape(al: Allocator, gpa: Allocator, sk: *sketch_.Sketch, kind: ShapeSketch) sketch_.Error!void {
    const P = struct {
        fn f(x: f64, y: f64) geom.Point {
            return .{ .x = x, .y = y };
        }
    }.f;
    const Ref = sketch_.PointRef;
    const o: Ref = .{ .geom = sketch_.origin };
    const w = 10.0;
    const h = 6.0;
    const r = 1.5;
    try sk.setParam(al, "w", "10");
    try sk.setParam(al, "h", "6");
    switch (kind) {
        .circle => {
            const c = try sk.addCircle(al, P(0, 0), w / 2, false);
            _ = try sk.addConstraint(al, .{ .kind = .{ .coincident = .{ .{ .geom = c, .role = .centre }, o } } });
            const d = try sk.addConstraint(al, .{ .kind = .{ .radius = .{ .g = c, .value = w / 2 } } });
            try sk.setExpr(al, d, "w / 2");
        },
        .rectangle => {
            const b = try sk.addSegment(al, P(-w / 2, -h / 2), P(w / 2, -h / 2), false);
            const rt = try sk.addSegment(al, P(w / 2, -h / 2), P(w / 2, h / 2), false);
            const t = try sk.addSegment(al, P(w / 2, h / 2), P(-w / 2, h / 2), false);
            const l = try sk.addSegment(al, P(-w / 2, h / 2), P(-w / 2, -h / 2), false);
            const segs = [_]sketch_.GeomId{ b, rt, t, l };
            for (0..4) |i| _ = try sk.addConstraint(al, .{ .kind = .{ .coincident = .{ .{ .geom = segs[i], .role = .end }, .{ .geom = segs[(i + 1) % 4], .role = .start } } } });
            _ = try sk.addConstraint(al, .{ .kind = .{ .horizontal = .{ .geom = b } } });
            _ = try sk.addConstraint(al, .{ .kind = .{ .horizontal = .{ .geom = t } } });
            _ = try sk.addConstraint(al, .{ .kind = .{ .vertical = .{ .geom = l } } });
            _ = try sk.addConstraint(al, .{ .kind = .{ .vertical = .{ .geom = rt } } });
            const corner: Ref = .{ .geom = b, .role = .start };
            try dim(al, sk, .{ .distance_x = .{ .a = o, .b = corner, .value = w / 2 } }, "w / 2");
            try dim(al, sk, .{ .distance_y = .{ .a = o, .b = corner, .value = h / 2 } }, "h / 2");
            try dim(al, sk, .{ .distance_x = .{ .a = corner, .b = .{ .geom = b, .role = .end }, .value = w } }, "w");
            try dim(al, sk, .{ .distance_y = .{ .a = .{ .geom = rt, .role = .start }, .b = .{ .geom = rt, .role = .end }, .value = h } }, "h");
        },
        .rounded_rectangle => {
            try sk.setParam(al, "r", "1.5");
            const x0 = -w / 2;
            const x1 = w / 2;
            const y0 = -h / 2;
            const y1 = h / 2;
            const b = try sk.addSegment(al, P(x0 + r, y0), P(x1 - r, y0), false);
            const br = try sk.addArc(al, P(x1 - r, y0 + r), P(x1 - r, y0), P(x1, y0 + r), false);
            const rt = try sk.addSegment(al, P(x1, y0 + r), P(x1, y1 - r), false);
            const tr = try sk.addArc(al, P(x1 - r, y1 - r), P(x1, y1 - r), P(x1 - r, y1), false);
            const t = try sk.addSegment(al, P(x1 - r, y1), P(x0 + r, y1), false);
            const tl = try sk.addArc(al, P(x0 + r, y1 - r), P(x0 + r, y1), P(x0, y1 - r), false);
            const l = try sk.addSegment(al, P(x0, y1 - r), P(x0, y0 + r), false);
            const bl = try sk.addArc(al, P(x0 + r, y0 + r), P(x0, y0 + r), P(x0 + r, y0), false);
            const ring = [_]sketch_.GeomId{ b, br, rt, tr, t, tl, l, bl };
            for (0..8) |i| _ = try sk.addConstraint(al, .{ .kind = .{ .coincident = .{ .{ .geom = ring[i], .role = .end }, .{ .geom = ring[(i + 1) % 8], .role = .start } } } });
            _ = try sk.addConstraint(al, .{ .kind = .{ .horizontal = .{ .geom = b } } });
            _ = try sk.addConstraint(al, .{ .kind = .{ .horizontal = .{ .geom = t } } });
            _ = try sk.addConstraint(al, .{ .kind = .{ .vertical = .{ .geom = l } } });
            _ = try sk.addConstraint(al, .{ .kind = .{ .vertical = .{ .geom = rt } } });
            // Each corner meets its sides smoothly: its centre square with
            // both its ends (a tangent at a shared end would be degenerate
            // for the solver).
            for ([_]sketch_.GeomId{ br, tr, tl, bl }, 0..) |arc, k| {
                const c: Ref = .{ .geom = arc, .role = .centre };
                const s0: Ref = .{ .geom = arc, .role = .start };
                const s1: Ref = .{ .geom = arc, .role = .end };
                // Corners 0 and 2 start on a horizontal side, 1 and 3 on a
                // vertical one.
                if (k % 2 == 0) {
                    _ = try sk.addConstraint(al, .{ .kind = .{ .vertical = .{ .points = .{ c, s0 } } } });
                    _ = try sk.addConstraint(al, .{ .kind = .{ .horizontal = .{ .points = .{ c, s1 } } } });
                } else {
                    _ = try sk.addConstraint(al, .{ .kind = .{ .horizontal = .{ .points = .{ c, s0 } } } });
                    _ = try sk.addConstraint(al, .{ .kind = .{ .vertical = .{ .points = .{ c, s1 } } } });
                }
            }
            for ([_]sketch_.GeomId{ tr, tl, bl }) |arc| _ = try sk.addConstraint(al, .{ .kind = .{ .equal = .{ .a = br, .b = arc } } });
            try dim(al, sk, .{ .radius = .{ .g = br, .value = r } }, "r");
            try dim(al, sk, .{ .distance_x = .{ .a = o, .b = .{ .geom = l, .role = .start }, .value = -x0 } }, "w / 2");
            try dim(al, sk, .{ .distance_y = .{ .a = o, .b = .{ .geom = b, .role = .start }, .value = -y0 } }, "h / 2");
            try dim(al, sk, .{ .distance_x = .{ .a = .{ .geom = l, .role = .start }, .b = .{ .geom = rt, .role = .start }, .value = w } }, "w");
            try dim(al, sk, .{ .distance_y = .{ .a = .{ .geom = b, .role = .start }, .b = .{ .geom = t, .role = .start }, .value = h } }, "h");
        },
        .slot => {
            const c = w / 2 - h / 2;
            const b = try sk.addSegment(al, P(-c, -h / 2), P(c, -h / 2), false);
            const ar = try sk.addArc(al, P(c, 0), P(c, -h / 2), P(c, h / 2), false);
            const t = try sk.addSegment(al, P(c, h / 2), P(-c, h / 2), false);
            const al_ = try sk.addArc(al, P(-c, 0), P(-c, h / 2), P(-c, -h / 2), false);
            const ring = [_]sketch_.GeomId{ b, ar, t, al_ };
            for (0..4) |i| _ = try sk.addConstraint(al, .{ .kind = .{ .coincident = .{ .{ .geom = ring[i], .role = .end }, .{ .geom = ring[(i + 1) % 4], .role = .start } } } });
            _ = try sk.addConstraint(al, .{ .kind = .{ .horizontal = .{ .geom = b } } });
            // Each end meets the sides smoothly: its centre square with both
            // its ends.
            for ([_]sketch_.GeomId{ ar, al_ }) |arc| for ([_]@TypeOf(o.role){ .start, .end }) |role| {
                _ = try sk.addConstraint(al, .{ .kind = .{ .vertical = .{ .points = .{ .{ .geom = arc, .role = .centre }, .{ .geom = arc, .role = role } } } } });
            };
            _ = try sk.addConstraint(al, .{ .kind = .{ .equal = .{ .a = ar, .b = al_ } } });
            try dim(al, sk, .{ .radius = .{ .g = ar, .value = h / 2 } }, "h / 2");
            try dim(al, sk, .{ .distance_x = .{ .a = o, .b = .{ .geom = ar, .role = .centre }, .value = c } }, "w / 2 - h / 2");
            try dim(al, sk, .{ .distance_y = .{ .a = o, .b = .{ .geom = ar, .role = .centre }, .value = 0 } }, "");
            try dim(al, sk, .{ .distance_x = .{ .a = .{ .geom = al_, .role = .centre }, .b = .{ .geom = ar, .role = .centre }, .value = 2 * c } }, "w - h");
        },
        .hexagon => {
            try sk.setParam(al, "h", "11.547005383792516");
            const hh: f64 = w / std.math.sqrt(3.0);
            const pts = [6]geom.Point{ P(0, hh), P(-w / 2, hh / 2), P(-w / 2, -hh / 2), P(0, -hh), P(w / 2, -hh / 2), P(w / 2, hh / 2) };
            var segs: [6]sketch_.GeomId = undefined;
            for (0..6) |i| segs[i] = try sk.addSegment(al, pts[i], pts[(i + 1) % 6], false);
            for (0..6) |i| _ = try sk.addConstraint(al, .{ .kind = .{ .coincident = .{ .{ .geom = segs[i], .role = .end }, .{ .geom = segs[(i + 1) % 6], .role = .start } } } });
            for (0..6) |i| {
                const v: Ref = .{ .geom = segs[i], .role = .start };
                if (i % 3 == 0) {
                    _ = try sk.addConstraint(al, .{ .kind = .{ .vertical = .{ .points = .{ o, v } } } });
                    try dim(al, sk, .{ .distance_y = .{ .a = o, .b = v, .value = hh } }, "h / 2");
                } else {
                    try dim(al, sk, .{ .distance_x = .{ .a = o, .b = v, .value = w / 2 } }, "w / 2");
                    try dim(al, sk, .{ .distance_y = .{ .a = o, .b = v, .value = hh / 2 } }, "h / 4");
                }
            }
        },
    }
    _ = try sk.solve(gpa);
}

fn dim(al: Allocator, sk: *sketch_.Sketch, kind: @FieldType(sketch_.Constraint, "kind"), expr: []const u8) sketch_.Error!void {
    const id = try sk.addConstraint(al, .{ .kind = kind });
    if (expr.len > 0) try sk.setExpr(al, id, expr);
}

/// Set while sheets are synced again after growing for a spill (once).
var spill_growing = false;

/// A field a newer Graven wrote that this one does not know: its name's
/// hash and its value's bytes, kept to be written back unchanged.
pub const KeptField = struct { hash: u32, bytes: []const u8 };

/// An archive entry of a kind this Graven does not know, kept to be
/// written back unchanged.
pub const KeptPart = struct { kind: []const u8, id: ?u128 = null, bytes: []const u8 };

/// A length as it was specified, and its size (Mnemopyx, 2026-11-23:
/// values keep the unit they were typed in and convert only when needed;
/// 2026-12-16: so do these; units of length, angle and ratio are a fixed
/// enum, zparades' `Unit`, written by name). `mm` is what any Graven draws
/// with, so one that meets a unit name it does not know still can: it
/// reads the length as mm (`onUnknownTag`).
pub const Length = struct {
    mm: f64,
    value: f64,
    unit: units_.Unit = .mm,

    pub fn ofMm(v: f64) Length {
        return .{ .mm = v, .value = v };
    }

    /// A quantity as typed (`units_.Quantity`), its size resolved against
    /// `reference` (mm) where it is relative.
    pub fn ofQuantity(q: units_.Quantity, reference: ?f64) ?Length {
        const v = q.resolve(reference) orelse return null;
        return .{ .mm = v, .value = q.value, .unit = q.unit };
    }

    /// Moved by `d` mm, in its own unit where it has a fixed size (a
    /// length unit), else in mm from then on.
    pub fn plus(l: Length, d: f64) Length {
        const u = l.unit.def();
        if (u.dimension == .length and u.base > 0) return .{ .mm = l.mm + d, .value = l.value + d / u.base, .unit = l.unit };
        return ofMm(l.mm + d);
    }

    /// Read from a file whose unit this Graven does not know: its size in mm.
    pub fn onUnknownTag(l: *Length) void {
        l.* = ofMm(l.mm);
    }
};

/// An edge of an `Extent`: a coordinate (±inf: no end that way), or a
/// distance in from the same edge of the parent container (its space's
/// bound, or the object holding it).
pub const Edge = union(enum) {
    at: Length,
    inset: Length,
};

/// A bounding box whose edges may be infinite or inset within the parent
/// container (`Fallback.extent`).
pub const Extent = struct {
    x0: Edge,
    y0: Edge,
    x1: Edge,
    y1: Edge,

    const inf = std.math.inf(f64);
    /// No end on any side (what it covers is not known from its record).
    pub const everywhere: Extent = .{ .x0 = .{ .at = .ofMm(-inf) }, .y0 = .{ .at = .ofMm(-inf) }, .x1 = .{ .at = .ofMm(inf) }, .y1 = .{ .at = .ofMm(inf) } };

    pub fn of(b: geom.Box) Extent {
        return .{ .x0 = .{ .at = .ofMm(b.x0) }, .y0 = .{ .at = .ofMm(b.y0) }, .x1 = .{ .at = .ofMm(b.x1) }, .y1 = .{ .at = .ofMm(b.y1) } };
    }

    /// The box, mm, its inset edges taken from `parent` (none: the parent
    /// has no end, so neither has an inset edge).
    pub fn resolve(e: Extent, parent: ?geom.Box) geom.Box {
        const P = parent orelse geom.Box{ .x0 = -inf, .y0 = -inf, .x1 = inf, .y1 = inf };
        return .{
            .x0 = switch (e.x0) { .at => |v| v.mm, .inset => |d| P.x0 + d.mm },
            .y0 = switch (e.y0) { .at => |v| v.mm, .inset => |d| P.y0 + d.mm },
            .x1 = switch (e.x1) { .at => |v| v.mm, .inset => |d| P.x1 - d.mm },
            .y1 = switch (e.y1) { .at => |v| v.mm, .inset => |d| P.y1 - d.mm },
        };
    }

    pub fn moved(e: Extent, d: Offset) Extent {
        var out = e;
        inline for (.{ "x0", "x1" }) |f| if (@field(out, f) == .at) {
            @field(out, f).at = @field(out, f).at.plus(d.x.mm);
        };
        inline for (.{ "y0", "y1" }) |f| if (@field(out, f) == .at) {
            @field(out, f).at = @field(out, f).at.plus(d.y.mm);
        };
        return out;
    }
};

/// A move, each axis a `Length`.
pub const Offset = struct {
    x: Length = .ofMm(0),
    y: Length = .ofMm(0),

    pub fn mm(o: Offset) geom.Point {
        return .{ .x = o.x.mm, .y = o.y.mm };
    }

    pub fn isZero(o: Offset) bool {
        return o.x.mm == 0 and o.y.mm == 0;
    }
};

/// A line without end (`both`) or a ray from `at` along `dir`.
pub const Ray = struct { at: geom.Point, dir: geom.Point, both: bool = true };

/// A path of a cached drawing (`Fallback.drawn`): its pieces in order,
/// mm in its space's coordinates, and how it is painted.
pub const DrawnPath = struct {
    pieces: []const DrawnPiece,
    closed: bool = false,
    /// Stroke colour (0xRRGGBBAA) and width, mm; none: not stroked.
    stroke: ?struct { rgba: u32, width: f64 } = null,
    /// Fill colour (0xRRGGBBAA); none: not filled.
    fill: ?u32 = null,
};

/// A piece of a cached drawing: a line, a circular arc (centre, radius,
/// start and end angles in radians, counter-clockwise) or a cubic curve.
pub const DrawnPiece = union(enum) {
    line: [2]geom.Point,
    arc: struct { centre: geom.Point, r: f64, a0: f64, a1: f64 },
    cubic: [4]geom.Point,
};

/// How an object looks to a Graven that does not handle its kind
/// (Mnemopyx, 2026-12-16: older versions present unhandled objects
/// consistently, by their bounding box or outline, marked unhandled):
/// written for every object in a layer by the version that made it.
pub const Fallback = struct {
    /// Its kind's name, kept for an object of a kind this Graven does
    /// not know (`LogicKind.unhandled`); empty otherwise.
    name: []const u8 = "",
    /// Its bounding box (Mnemopyx, 2026-12-16: required; infinite per
    /// axis where it has no end; an edge may be an inset within its
    /// parent container), mm, in its space's coordinates.
    extent: Extent = .everywhere,
    /// Its outline, a closed polyline in the same coordinates; empty:
    /// draw the box.
    outline: []const geom.Point = &.{},
    /// Its drawn elements as they looked when saved, as basic geometry
    /// (Mnemopyx, 2026-12-16: a parameterized object built by its
    /// construction action may include a cached drawing): derived, so a
    /// Graven that handles the kind ignores it; one that does not draws
    /// it in place of the outline. Written only by kinds that choose to.
    drawn: []const DrawnPath = &.{},
    /// The hash of the inputs `drawn` was made from (0: none).
    drawn_hash: u64 = 0,
    /// For an object without end (Mnemopyx, 2026-12-16: some are
    /// conceptually infinite, clipped to the viewport when drawn): lines
    /// and rays a Graven that does not handle it draws clipped.
    unbounded: []const Ray = &.{},
    /// A move not yet applied to the object itself, mm (Mnemopyx,
    /// 2026-12-16: unhandled objects may still be moved when their
    /// position and outline are known): a Graven that does not handle
    /// the kind adds to it, and shifts what it draws by it; one that
    /// does applies it to the object on opening and clears it.
    moved: Offset = .{},
};

/// What `Model.logic` holds: a space's list each object comes from (its
/// field of `Space`), and panels.
pub const LogicKind = enum {
    regions,
    tables,
    grids,
    groups,
    generated,
    projections,
    ref_planes,
    views,
    images,
    figure_places,
    sketch_views,
    guides,
    panels,
    /// Placed 3D models (after `panels`: files of 16 Dec wrote kinds by
    /// number, so a new tag goes last).
    models,
    /// Of a kind this Graven does not know: its name and look are in
    /// `LogicStore.fallback`. Never written as itself.
    unhandled,
};
pub const Logic = @import("graven_core").Spaces(LogicKind);

/// `Model.logic`: the store, saved as each space's layers in order with
/// their members (`LogicFile`), the layer order and every object's layer
/// the document's lists and `layer` fields take on opening.
pub const LogicStore = struct {
    s: Logic = .{},
    /// Each object's look for a Graven that does not handle its kind:
    /// made for every object before writing (`Model.makeFallbacks`), and
    /// kept as read for an object of a kind this one does not know.
    fallback: std.AutoHashMapUnmanaged(CoreId, Fallback) = .empty,
    /// Each layer's look, by the layer's core ID (none: the default).
    looks: @import("graven_core").Facet(LayerLook) = .{},
    /// Each placed object's position in its parent's frame (its `at` or
    /// `origin`), by its core ID: the saved record (`LogicFile.places`).
    /// For now the objects' own fields are what Graven reads and edits;
    /// `Model.syncPlaces` writes them here after every action, and
    /// `placesToObjects` gives them back on opening.
    places: @import("graven_core").Facet(Position) = .{},
    /// Each named object's name, by its core ID: the saved record
    /// (`LogicFile.names`), read through `Model.nameOf`; `Model.syncNames`
    /// writes a kind's own `name` field here (where one still has one)
    /// after every action.
    names: @import("graven_core").Texts = .{},

    pub const File = LogicFile;

    pub fn toFile(v: LogicStore, a: Allocator) Allocator.Error!LogicFile {
        const ids = try a.alloc(CoreId, v.s.spaces.count());
        var it = v.s.spaces.keyIterator();
        var n: usize = 0;
        while (it.next()) |k| : (n += 1) ids[n] = k.*;
        // In ID order, so a file does not depend on a map's order.
        std.mem.sort(CoreId, ids, {}, struct {
            fn lt(_: void, x: CoreId, y: CoreId) bool {
                return @intFromEnum(x) < @intFromEnum(y);
            }
        }.lt);
        const spaces = try a.alloc(LogicFile.OfSpace, ids.len);
        for (ids, spaces) |id, *out| {
            const seq = v.s.layersOf(id).?;
            const layers = try a.alloc(LogicFile.OfLayer, seq.len());
            for (layers, 0..) |*l, i| {
                const lid = seq.at(@intCast(i));
                const ms = v.s.membersOf(lid).?;
                const members = try a.alloc(LogicFile.OfMember, ms.len());
                for (members, 0..) |*mb, j| {
                    const oid = ms.at(@intCast(j));
                    const kind = v.s.kindOf(oid).?;
                    const fb = v.fallback.get(oid) orelse Fallback{};
                    mb.* = .{
                        .id = oid,
                        .kind = if (kind == .unhandled) fb.name else @tagName(kind),
                        .extent = fb.extent,
                        .outline = fb.outline,
                        .drawn = fb.drawn,
                        .drawn_hash = fb.drawn_hash,
                        .unbounded = fb.unbounded,
                        .pending_move = fb.moved,
                    };
                }
                l.* = .{ .id = lid, .objects = members, .look = v.looks.get(lid) orelse .{} };
            }
            out.* = .{ .id = id, .layers = layers };
        }
        // Places in ID order, so a file does not depend on a map's order.
        const places = try a.alloc(LogicFile.OfPlace, v.places.count());
        var pi = v.places.iterator();
        var np: usize = 0;
        while (pi.next()) |e| : (np += 1) places[np] = .{ .id = e.key_ptr.*, .x = e.value_ptr.x, .y = e.value_ptr.y };
        std.mem.sort(LogicFile.OfPlace, places, {}, struct {
            fn lt(_: void, x: LogicFile.OfPlace, y: LogicFile.OfPlace) bool {
                return @intFromEnum(x.id) < @intFromEnum(y.id);
            }
        }.lt);
        // Names likewise.
        const named = try a.alloc(LogicFile.OfName, v.names.count());
        var ni = v.names.iterator();
        var nn: usize = 0;
        while (ni.next()) |e| : (nn += 1) named[nn] = .{ .id = e.key_ptr.*, .text = e.value_ptr.* };
        std.mem.sort(LogicFile.OfName, named, {}, struct {
            fn lt(_: void, x: LogicFile.OfName, y: LogicFile.OfName) bool {
                return @intFromEnum(x.id) < @intFromEnum(y.id);
            }
        }.lt);
        return .{ .spaces = spaces, .places = places, .names = named };
    }

    pub fn fromFile(f: LogicFile, a: Allocator) !LogicStore {
        var st: LogicStore = .{};
        for (f.places) |pl| if (pl.id != .none) try st.places.set(a, pl.id, .{ .x = pl.x, .y = pl.y });
        for (f.names) |nm| if (nm.id != .none) try st.names.set(a, nm.id, nm.text);
        for (f.spaces) |sp| {
            try st.s.createSpace(a, sp.id, .full);
            for (sp.layers, 0..) |l, i| {
                try st.s.addLayer(a, sp.id, @intCast(i), l.id);
                if (l.look) |look| try st.looks.set(a, l.id, look);
                for (l.objects, 0..) |mb, j| {
                    // A kind this Graven does not know is kept, by name,
                    // with its look: never refused (docs/data-model.md).
                    const kind = kindNamed(mb.kind) orelse .unhandled;
                    try st.s.add(a, l.id, @intCast(j), mb.id, kind);
                    try st.fallback.put(a, mb.id, .{
                        .name = if (kind == .unhandled) mb.kind else "",
                        .extent = mb.extent,
                        .outline = mb.outline,
                        .drawn = mb.drawn,
                        .drawn_hash = mb.drawn_hash,
                        .unbounded = mb.unbounded,
                        .moved = mb.pending_move,
                    });
                }
            }
        }
        return st;
    }
};

fn kindNamed(name: []const u8) ?LogicKind {
    inline for (@typeInfo(LogicKind).@"enum".field_names) |n| {
        if (comptime std.mem.eql(u8, n, "unhandled")) continue;
        if (std.mem.eql(u8, n, name)) return @field(LogicKind, n);
    }
    return null;
}

/// How `Model.logic` is written: each space's layers in order (bottom
/// first), each with its members in order.

pub const LogicFile = struct {
    spaces: []const OfSpace = &.{},
    /// Placed objects' positions (`LogicStore.places`), in ID order.
    places: []const OfPlace = &.{},
    /// Named objects' names (`LogicStore.names`), in ID order.
    names: []const OfName = &.{},
    pub const OfPlace = struct { id: CoreId, x: f64, y: f64 };
    pub const OfName = struct { id: CoreId, text: []const u8 };
    pub const OfSpace = struct { id: CoreId, layers: []const OfLayer };
    pub const OfLayer = struct {
        id: CoreId,
        /// Its look (absent in files from before looks moved here).
        look: ?LayerLook = null,
        /// Its objects in order (bottom first).
        objects: []const OfMember = &.{},
    };
    /// `kind` by name, never as an enum: a reader that does not know it
    /// keeps the object as unhandled and shows it by `bounds` or
    /// `outline`.
    pub const OfMember = struct {
        id: CoreId,
        kind: []const u8,
        /// Required: every writer gives it.
        extent: Extent,
        outline: []const geom.Point = &.{},
        drawn: []const DrawnPath = &.{},
        drawn_hash: u64 = 0,
        unbounded: []const Ray = &.{},
        /// `Fallback.moved`.
        pending_move: Offset = .{},
    };
};

pub const Model = struct {
    /// Owns every string and list in the model.
    arena: std.heap.ArenaAllocator,
    sheet: Sheet = .{},
    /// Whether the document has a sheet: false for a canvas started with
    /// `startCanvas`, where work is drafted without one.
    has_sheet: bool = true,
    /// The document is a workbook: it holds sheets alone, in order, and
    /// lives in a project as its own file (Mnemopyx, 2026-12-13). A part
    /// (false) is everything else.
    workbook: bool = false,
    /// A workbook's own style: properties under every sheet's (cells'
    /// output formats first), each sheet's style inheriting them
    /// (`Style.inherited`, kept in step by `syncSheets`).
    workbook_style: sheet_style.Style = .{},
    /// The document's units, chosen when its canvas was made: how lengths
    /// are shown and typed outside a sheet. Lengths are stored in mm.
    units: Units = .mm,
    /// The canvas (space 0) and the frames, once the document is a canvas.
    /// Each lives in its object's part (`space_list.zig`); add with `adopt`.
    spaces: std.ArrayList(*Space) = .empty,
    panels: std.ArrayList(Panel) = .empty,
    tiles: std.ArrayList(Tile) = .empty,
    prototypes: std.ArrayList(TilePrototype) = .empty,
    /// The document's sketches; spaces hold views of them.
    /// Each lives in its object's part (`space_list.zig`); add with `adopt`.
    sketches: std.ArrayList(*SketchItem) = .empty,
    /// The document's figures: line art kept as prototypes, ink only
    /// (see `figure.zig`).
    figures: std.ArrayList(figure_.Figure) = .empty,
    /// Image files kept in the document, which image fills paint with.
    image_files: std.ArrayList(ImageFile) = .empty,
    /// 3D parts read for reference, by file (see `Reference3d`).
    references3d: std.ArrayList(Reference3d) = .empty,
    /// The built-in Blank prototype, once a blank has been made.
    blank_prototype: ?PrototypeId = null,
    styles: std.ArrayList(TextStyle) = .empty,
    /// Named paragraph settings, which paragraphs of flows take.
    paragraph_styles: std.ArrayList(ParagraphStyle) = .empty,
    /// Named pens (see `StrokeStyle`): what inked line art is drawn with.
    stroke_styles: std.ArrayList(StrokeStyle) = .empty,
    connector_styles: std.ArrayList(ConnectorStyle) = .empty,
    /// Named fills (see `FillStyle`): what sketch areas are filled with.
    fill_styles: std.ArrayList(FillStyle) = .empty,
    /// The fill style new fills take.
    current_fill: ObjectId = .none,
    /// Named colours pens and fill styles take (`DocColour`).
    colours: std.ArrayList(DocColour) = .empty,
    /// The stroke style new ink takes (`.none`: the first, or a default
    /// made when first wanted).
    current_stroke: ObjectId = .none,
    /// Style templates, which new flows' styles are copied from (see
    /// `StyleTemplate`); the first is the Default.
    templates: std.ArrayList(StyleTemplate) = .empty,
    /// The document's cases of sorts (see `Case`; Graven's own are
    /// `builtin_cases`).
    cases: std.ArrayList(Case) = .empty,
    /// The flows: content and the tracks it runs through (see `Flow`).
    /// Each lives in its object's part (`space_list.zig`, Mnemopyx
    /// 2026-12-19); these point into them. Add one with `adopt`.
    flows: std.ArrayList(*Flow) = .empty,
    /// Articles: flows set on pages (plan 10).
    articles: std.ArrayList(Article) = .empty,
    /// Ranges of flows placed on tracks, one paragraph per track
    /// (Mnemopyx, 2026-12-19; see `FlowPlacement`).
    flow_placements: std.ArrayList(FlowPlacement) = .empty,
    /// Legend sheets: keypads' slot content as tables (see `LegendSheet`).
    /// Each lives in its object's part (`space_list.zig`); add with `adopt`.
    sheets: std.ArrayList(*LegendSheet) = .empty,
    /// Library objects' parameters taking their values from sheets' cells.
    param_links: std.ArrayList(ParamLink) = .empty,
    /// Properties holding expressions (`Binding`).
    bindings: std.ArrayList(Binding) = .empty,
    /// Pieces made from sheets' rows, the sheet named by ID (`Generator`).
    generators: std.ArrayList(Generator) = .empty,
    /// The process profiles its panels are made with (see `process`).
    processes: std.ArrayList(Process) = .empty,
    /// The materials its plans make parts of (see `manufacture`).
    materials: std.ArrayList(manufacture.DocMaterial) = .empty,
    /// How its products are made: manufacturing plans, each over one or
    /// more panels (see `manufacture`); the active one is exported.
    /// Each plan's data lives in its space object's part (Mnemopyx,
    /// 2026-12-19: plans first onto the Graven Object Model); these point
    /// there, in the order made. Saved with `space_list`, never here.
    plans: std.ArrayList(*manufacture.Plan) = .empty,
    active_plan: ObjectId = .none,
    /// The project's spaces in the order they are listed (Mnemopyx,
    /// 2026-12-19: one list, grouping by type optional), by ID.
    space_order: IdOrder = .{},
    /// The same spaces as typed objects of the Graven Object Model
    /// (`space_list.zig`), in that order (`syncSpaceList`). Saved through
    /// gom4z's serialization: it holds the plans' data.
    space_list: space_list_.SpaceList = .{},
    /// Parametric constraints on objects' features (see `constrain`).
    constraints: std.ArrayList(Constraint) = .empty,
    /// The unit each measurement is shown and typed in, where a person
    /// chose one (see `MeasureUnit`); others show their label's.
    measure_units: std.ArrayList(MeasureUnit) = .empty,
    /// Bumped by every action, so callers can tell when to re-solve.
    revision: u64 = 0,
    /// The sheets on the reactive model (`sheet_react.zig`: gom4z's react
    /// layer, a step per sheet applying its formulas), over the sheets'
    /// formulas as one zliveval program (`calc.zig`): derived, never
    /// saved; made in `syncSheets`.
    sheet_react: ?*sheet_react_.Runtime = null,
    /// Above 0 while a sheet block's edits are applied
    /// (`applySheetBlock`): syncs wait for the block's end. Never saved.
    sheet_hold: u32 = 0,
    /// The model was read from a file of an older kind and brought up to
    /// date (sheets' cells into their tables): `file.openFile` writes its
    /// checkpoint again. Never saved.
    upgraded: bool = false,
    /// The document's spaces on `lib/core`'s logical model (`core.Spaces`):
    /// every space by its core ID, its layers in order (bottom first) and
    /// every object it holds on its layer. Made again from the document
    /// after every action (`syncLogic`) and before writing; saved, and on
    /// opening the document's layer order and objects' layers are taken
    /// from it (`layersFromLogic`).
    logic: LogicStore = .{},
    /// The model's own fields a newer Graven wrote that this one does not
    /// know, written back as read.
    unknown_fields: []const KeptField = &.{},
    /// Archive entries of kinds this Graven does not know (a newer one's),
    /// written back as read. Never in the model block.
    kept_parts: []const KeptPart = &.{},

    pub const Error = Allocator.Error || error{ NoRoom, DuplicateDesignator, NoSuchPrototype, NoSuchTile, NoSuchTrack, NoSuchLayer, DuplicateTrack, PrototypeInUse, NoSuchRow, NoSuchItem, NoSuchStyle, BadSize, OffSheet, NotCompliant, ViewCycle, StyleLoop, BadValue, NoSuchObject, BadConstraint, BadJoin, NotFullyConstrained, NotEnclosed, SketchInUse, ReferenceInUse, ProcessInUse, MaterialInUse, NotOnACurve, Sealed, Conflict, FlowHasText } || sketch_.Error;

    pub fn init(gpa: Allocator) Model {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(m: *Model) void {
        m.arena.deinit();
        m.* = undefined;
    }

    fn a(m: *Model) Allocator {
        return m.arena.allocator();
    }

    /// The index of tile `id` in the list, if it is one.
    pub fn tileIndex(m: *const Model, id: TileId) ?usize {
        if (id == .none) return null;
        for (m.tiles.items, 0..) |t, i| if (t.id == id) return i;
        return null;
    }

    /// Tile `id`, which must be one of the document's.
    pub fn tile(m: *Model, id: TileId) *Tile {
        return &m.tiles.items[m.tileIndex(id).?];
    }

    pub fn tileConst(m: *const Model, id: TileId) *const Tile {
        return &m.tiles.items[m.tileIndex(id).?];
    }

    /// The index of prototype `id` in the list, if it is one.
    pub fn protoIndex(m: *const Model, id: PrototypeId) ?usize {
        if (id == .none) return null;
        for (m.prototypes.items, 0..) |p, i| if (p.id == id) return i;
        return null;
    }

    /// Prototype `id`, which must be one of the document's.
    pub fn proto(m: *const Model, id: PrototypeId) *TilePrototype {
        return &m.prototypes.items[m.protoIndex(id).?];
    }

    /// The prototype tile `id` is an instance of.
    pub fn prototypeOf(m: *const Model, id: TileId) *const TilePrototype {
        return m.proto(m.tileConst(id).prototype);
    }

    // Actions -----------------------------------------------------------

    /// A new text style named `name`, of size `size`, with no faces of its
    /// own (its base's, else the default face) and no rules.
    pub fn addStyle(m: *Model, name: []const u8, size: StyleSize) Error!StyleId {
        if (!(size.cap_height > 0)) return error.BadSize;
        const id = m.newId();
        try m.styles.append(m.a(), .{ .id = id, .cap_height = size.cap_height, .em_size = size.em_size, .line_pitch = size.line_pitch, .base = size.base });
        try m.nameItem(&m.styles.items[m.styles.items.len - 1], try m.a().dupe(u8, name));
        m.revision += 1;
        return id;
    }

    /// The index of text style `id` in the list (`.none`: the first one).
    pub fn styleIndex(m: *const Model, id: StyleId) ?usize {
        if (id == .none) return if (m.styles.items.len > 0) 0 else null;
        for (m.styles.items, 0..) |st, i| if (st.id == id) return i;
        return null;
    }

    /// Text style `id`, which must be one of the document's.
    pub fn textStyle(m: *const Model, id: StyleId) *TextStyle {
        return &m.styles.items[m.styleIndex(id).?];
    }

    /// The index of paragraph style `id` in the list.
    pub fn paraIndex(m: *const Model, id: ParaId) ?usize {
        if (id == .none) return null;
        for (m.paragraph_styles.items, 0..) |ps, i| if (ps.id == id) return i;
        return null;
    }

    /// Paragraph style `id`, if it is one of the document's.
    pub fn paraStyle(m: *const Model, id: ParaId) ?*ParagraphStyle {
        return &m.paragraph_styles.items[m.paraIndex(id) orelse return null];
    }

    // Text styles ------------------------------------------------------------

    fn dupeFontName(m: *Model, n: FontName) Allocator.Error!FontName {
        return .{ .family = try m.a().dupe(u8, n.family), .style = try m.a().dupe(u8, n.style) };
    }

    fn styleMut(m: *Model, id: StyleId) Error!*TextStyle {
        return &m.styles.items[m.styleIndex(id) orelse return error.NoSuchStyle];
    }

    /// Renames style `id`.
    pub fn renameStyle(m: *Model, id: StyleId, name: []const u8) Error!void {
        try m.nameItem(try m.styleMut(id), try m.a().dupe(u8, name));
        m.revision += 1;
    }

    /// Sets style `id`'s line pitch, baseline to baseline in cap heights;
    /// null takes it from its text face (ascender to descender).
    pub fn setLinePitch(m: *Model, id: StyleId, pitch: ?f64) Error!void {
        if (pitch) |p| if (!(p > 0)) return error.BadSize;
        (try m.styleMut(id)).line_pitch = pitch;
        m.revision += 1;
    }

    /// Sets the style style `id` takes its faces and rules from where it
    /// sets none of its own (none: no base). Refused where it would loop.
    pub fn setStyleBase(m: *Model, id: StyleId, base: StyleId) Error!void {
        if (base != .none) {
            if (m.styleIndex(base) == null) return error.NoSuchStyle;
            var at = base;
            var n: usize = 0;
            while (at != .none) : (n += 1) {
                if (at == id or n > m.styles.items.len) return error.StyleLoop;
                at = m.textStyle(at).base;
            }
        }
        (try m.styleMut(id)).base = base;
        m.revision += 1;
    }

    /// Sets the font style `id` sets role `role` in ("text", "italic",
    /// "bold", "bold_italic", "math", or any other name: a fallback, tried
    /// in the order they were set); null removes it.
    pub fn setStyleFace(m: *Model, id: StyleId, role: []const u8, font: ?FontName) Error!void {
        const st = try m.styleMut(id);
        const at: ?usize = for (st.faces.items, 0..) |f, i| {
            if (std.mem.eql(u8, f.role, role)) break i;
        } else null;
        if (font) |f| {
            const v: StyleFace = .{ .role = try m.a().dupe(u8, role), .font = try m.dupeFontName(f) };
            if (at) |i| st.faces.items[i] = v else try st.faces.append(m.a(), v);
        } else if (at) |i| _ = st.faces.orderedRemove(i);
        m.revision += 1;
    }

    /// Sets parameter `param` to `value` in style `id`, for every object
    /// (kind null) or for objects of `kind`; null removes the rule.
    pub fn setStyleRule(m: *Model, id: StyleId, kind: ?glyphic.Kind, param: glyphic.Param, value: ?glyphic.Value) Error!void {
        const st = try m.styleMut(id);
        const at: ?usize = for (st.rules.items, 0..) |r, i| {
            if (r.kind == kind and r.param == param) break i;
        } else null;
        if (value) |v| {
            glyphic.param.check(param, v) catch return error.BadValue;
            var owned = v;
            if (v == .name) owned = .{ .name = try m.a().dupe(u8, v.name) };
            const r: StyleRule = .{ .kind = kind, .param = param, .value = owned };
            if (at) |i| st.rules.items[i] = r else try st.rules.append(m.a(), r);
        } else if (at) |i| _ = st.rules.orderedRemove(i);
        m.revision += 1;
    }

    /// How many styles take style `id` as their base.
    pub fn styleUsers(m: *const Model, id: StyleId) usize {
        var n: usize = 0;
        for (m.styles.items) |st| {
            if (st.base == id) n += 1;
        }
        return n;
    }

    /// Gives the part its canvas, in `units`. Returns the canvas's index
    /// among the spaces. A part need not have one (the owner, 2026-11-28:
    /// a part may start with a sketch, in its own space); it has at most
    /// one, the first space that is not a sketch's own (`canvasIndex`), so
    /// space 0 in every document made before parts.
    pub fn startCanvas(m: *Model, units: Units) Error!usize {
        if (m.panels.items.len > 0 and m.spaces.items.len == 0) return error.NoRoom;
        if (m.canvasIndex() != null) return error.NoRoom;
        // A part's units are chosen when it is made; its first canvas keeps
        // them once there is something in it measured in them.
        if (m.spaces.items.len == 0) m.units = units;
        m.has_sheet = false;
        const ci = m.spaces.items.len;
        _ = try m.adopt("spaces", .{ .id = m.newId() });
        try m.nameItem(m.spaces.items[m.spaces.items.len - 1], "Canvas");
        try m.addBaseLayer(ci);
        m.revision += 1;
        return ci;
    }

    /// The canvas's index among the spaces: the first space that is not a
    /// sketch's own (frames are made after it); null for a part with none.
    pub fn canvasIndex(m: *const Model) ?usize {
        for (m.spaces.items, 0..) |sp, i| if (!sp.own()) return i;
        return null;
    }

    /// Whether space `space` is the canvas (not a frame, not a sketch's
    /// own space).
    pub fn isCanvas(m: *const Model, space: usize) bool {
        return if (m.canvasIndex()) |ci| ci == space else false;
    }

    /// Whether the part has nothing in it yet: no canvas, no sketch, no
    /// sheet (a new part, before its first content is chosen).
    pub fn isEmptyPart(m: *const Model) bool {
        // A worksheet or a flow alone is content: a part may start with
        // either, no canvas made (the owner, 2026-12-11).
        return !m.has_sheet and m.spaces.items.len == 0 and m.panels.items.len == 0 and m.sheets.items.len == 0 and m.flows.items.len == 0;
    }

    /// A new object ID.
    /// Gives a core ID (`CoreId.fresh`) to every space, layer, panel and
    /// object a space holds that has none, or that shares one with an
    /// object before it (a copy). Run after every action, where the IDs it
    /// makes are recorded with the action and given back on replay
    /// (`history`), and on opening a file from before them. Whether it
    /// gave any.
    threadlocal var copy_from: ?*Model = null;

    pub fn giveIds(m: *Model) Allocator.Error!bool {
        var seen: std.AutoHashMapUnmanaged(CoreId, void) = .empty;
        defer seen.deinit(m.arena.child_allocator);
        var gave = false;
        copy_from = m;
        defer copy_from = null;
        const give = struct {
            fn f(gpa: Allocator, set: *std.AutoHashMapUnmanaged(CoreId, void), uid: *CoreId, any: *bool) Allocator.Error!void {
                if (uid.* == .none or set.contains(uid.*)) {
                    const was = uid.*;
                    uid.* = CoreId.fresh();
                    any.* = true;
                    // A copy: its position and look start as its
                    // original's.
                    if (was != .none) if (copy_from) |mm| {
                        if (mm.logic.places.get(was)) |p| mm.logic.places.set(mm.a(), uid.*, p) catch |e| if (e == error.OutOfMemory) return error.OutOfMemory;
                        if (mm.logic.names.get(was)) |n| {
                            const own = try mm.a().dupe(u8, n);
                            mm.logic.names.set(mm.a(), uid.*, own) catch |e| if (e == error.OutOfMemory) return error.OutOfMemory;
                        }
                    };
                }
                try set.put(gpa, uid.*, {});
            }
        }.f;
        const gpa = m.arena.child_allocator;
        for (m.spaces.items) |sp| {
            try give(gpa, &seen, &sp.id, &gave);
            for (sp.layers.items) |*l| try give(gpa, &seen, &l.id, &gave);
            inline for (@typeInfo(Space).@"struct".field_names, @typeInfo(Space).@"struct".field_types) |fname, ftype| {
                if (comptime isItemList(ftype)) for (@field(sp, fname).items) |*it| try give(gpa, &seen, &it.id, &gave);
            }
        }
        for (m.panels.items) |*pn| {
            try give(gpa, &seen, &pn.id, &gave);
            // Tracks in panels: flows know them by it (`Flow.order`).
            for (pn.regions.items) |*r| try give(gpa, &seen, &r.id, &gave);
            for (pn.tables.items) |*t| try give(gpa, &seen, &t.id, &gave);
            for (pn.grids.items) |*g| try give(gpa, &seen, &g.id, &gave);
        }
        inline for (top_named) |fname| for (@field(m, fname).items) |*it| try give(gpa, &seen, &itemOf(it).id, &gave);
        for (m.cases.items) |*it| try give(gpa, &seen, &it.id, &gave);
        return gave;
    }

    /// Brings `logic` up to what the document holds, which it is the
    /// authority for: what it has keeps its place and its layer (changed
    /// only through it: `putOnLayer`, `moveLayer`), and the objects'
    /// `layer` fields are made from it; a space, layer or object new to it
    /// is added (an object on the layer its field names, none: the base
    /// layer; a layer at its place in the list), one gone is taken out.
    /// Run after every action, after `giveIds`, and before writing.
    /// The project's spaces as one typed list in the project's order: new
    /// ones after the rest, gone ones dropped (`space_list.zig`).
    pub fn syncSpaceList(m: *Model) Allocator.Error!void {
        const al = m.a();
        var present: std.ArrayList(space_list_.Entry) = .empty;
        for (m.spaces.items) |sp| if (!sp.own() and sp.id != .none) try present.append(al, .{ .id = sp.id, .kind = .canvas, .obj = space_list_.objectOf(.canvas, sp) });
        for (m.sketches.items) |sk| if (sk.id != .none) try present.append(al, .{ .id = sk.id, .kind = .sketch, .obj = space_list_.objectOf(.sketch, sk) });
        for (m.sheets.items) |sh| if (sh.id != .none) try present.append(al, .{ .id = sh.id, .kind = .sheet, .obj = space_list_.objectOf(.sheet, sh) });
        for (m.flows.items) |f| if (f.id != .none and (f.first_order or f.trackCount() == 0)) try present.append(al, .{ .id = f.id, .kind = .flow, .obj = space_list_.objectOf(.flow, f) });
        for (m.plans.items) |pl| if (pl.id != .none) try present.append(al, .{ .id = pl.id, .kind = .plan, .obj = space_list_.planObject(pl) });
        m.space_list.sync(al, present.items, &m.space_order.s) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => unreachable,
        };
    }

    /// Moves the listed space at `from` to `to` in the project's order.
    pub fn moveListedSpace(m: *Model, from: usize, to: usize) Allocator.Error!void {
        const n = m.space_list.items.items.len;
        if (from >= n or to >= n or from == to) return;
        m.space_list.move(m.a(), from, to, &m.space_order.s) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => unreachable,
        };
    }

    pub fn syncLogic(m: *Model) Allocator.Error!void {
        try m.syncSpaceList();
        const al = m.a();
        const lg = &m.logic.s;
        const gpa = m.arena.child_allocator;
        var present: std.AutoHashMapUnmanaged(CoreId, void) = .empty;
        defer present.deinit(gpa);
        const all: Logic.Kinds = .full;
        for (m.spaces.items) |sp| {
            if (sp.id == .none) continue;
            try present.put(gpa, sp.id, {});
            if (!lg.isSpace(sp.id)) lg.createSpace(al, sp.id, all) catch |e| return logicFailed(e);
            for (sp.layers.items, 0..) |l, i| {
                try present.put(gpa, l.id, {});
                if (lg.spaceOfLayer(l.id) == null) {
                    const at = @min(i, lg.layersOf(sp.id).?.len());
                    lg.addLayer(al, sp.id, @intCast(at), l.id) catch |e| return logicFailed(e);
                }
            }
            inline for (@typeInfo(Space).@"struct".field_names, @typeInfo(Space).@"struct".field_types) |fname, ftype| {
                if (comptime isItemList(ftype)) {
                    const kind = comptime @field(LogicKind, fname);
                    for (@field(sp, fname).items) |*it| {
                        try present.put(gpa, it.id, {});
                        try m.placeInLogic(sp, it.id, kind);
                    }
                }
            }
        }
        for (m.panels.items) |*pn| {
            const si = m.spaceIndex(pn.space) orelse continue;
            try present.put(gpa, pn.id, {});
            try m.placeInLogic(m.spaces.items[si], pn.id, .panels);
        }
        // What the document no longer has: objects, then layers, then
        // spaces.
        var gone: std.ArrayList(CoreId) = .empty;
        defer gone.deinit(gpa);
        var oi = lg.objects.keyIterator();
        // (An object of a kind this Graven does not know is in no list:
        // it stays while its layer does.)
        while (oi.next()) |k| if (!present.contains(k.*) and lg.kindOf(k.*).? != .unhandled) try gone.append(gpa, k.*);
        for (gone.items) |id| lg.remove(al, id) catch |e| return logicFailed(e);
        gone.clearRetainingCapacity();
        var li = lg.layers.keyIterator();
        while (li.next()) |k| if (!present.contains(k.*)) try gone.append(gpa, k.*);
        for (gone.items) |id| {
            // What it still holds (unhandled objects) goes with it.
            const ms = lg.membersOf(id).?;
            while (ms.len() > 0) {
                const o = ms.at(0);
                lg.remove(al, o) catch |e| return logicFailed(e);
                _ = m.logic.fallback.remove(o);
            }
            lg.removeLayer(al, id) catch |e| return logicFailed(e);
        }
        gone.clearRetainingCapacity();
        var si = lg.spaces.keyIterator();
        while (si.next()) |k| if (!present.contains(k.*)) try gone.append(gpa, k.*);
        for (gone.items) |id| lg.destroySpace(al, id) catch |e| return logicFailed(e);
        try m.syncPlaces();
        try m.syncNames();
        _ = try m.syncFlowContent();
    }

    /// Every flow's items given core IDs (new ones, and copies that share
    /// one, get their own), and its `content` order made theirs: after
    /// every action (end of `syncLogic`) and before writing.
    pub fn syncFlowContent(m: *Model) Allocator.Error!bool {
        const gpa = m.arena.child_allocator;
        var seen: std.AutoHashMapUnmanaged(CoreId, void) = .empty;
        defer seen.deinit(gpa);
        var gave = false;
        for (m.flows.items) |f| {
            for (f.items.items) |*it| {
                if (it.id == .none or seen.contains(it.id)) {
                    it.id = CoreId.fresh();
                    gave = true;
                }
                try seen.put(gpa, it.id, {});
            }
            const seq = &f.content.s;
            const same = seq.len() == f.items.items.len and for (f.items.items, 0..) |it, k| {
                if (seq.at(@intCast(k)) != it.id) break false;
            } else true;
            if (same) continue;
            seq.remove(m.a(), 0, seq.len()) catch {};
            const ids = try gpa.alloc(CoreId, f.items.items.len);
            defer gpa.free(ids);
            for (f.items.items, ids) |it, *id| id.* = it.id;
            seq.insert(m.a(), 0, ids) catch |e| switch (e) {
                error.OutOfMemory => return error.OutOfMemory,
                else => unreachable,
            };
        }
        return gave;
    }

    /// On opening: each flow's items put in its saved `content` order
    /// (items it does not name, after them). Before `syncLogic`.
    pub fn itemsInOrder(m: *Model) Allocator.Error!void {
        const gpa = m.arena.child_allocator;
        for (m.flows.items) |f| {
            const seq = &f.content.s;
            if (seq.len() == 0 or f.items.items.len == 0) continue;
            var out: std.ArrayList(Item) = try .initCapacity(m.a(), f.items.items.len);
            var by: std.AutoHashMapUnmanaged(CoreId, usize) = .empty;
            defer by.deinit(gpa);
            for (f.items.items, 0..) |it, k| if (it.id != .none) try by.put(gpa, it.id, k);
            const used = try gpa.alloc(bool, f.items.items.len);
            defer gpa.free(used);
            @memset(used, false);
            for (0..seq.len()) |k| if (by.get(seq.at(@intCast(k)))) |i| if (!used[i]) {
                used[i] = true;
                out.appendAssumeCapacity(f.items.items[i]);
            };
            for (f.items.items, used) |it, u| if (!u) out.appendAssumeCapacity(it);
            f.items = out;
        }
    }

    /// Calls `f(ctx, uid, *point)` for every placed object: space-held
    /// objects with a position (`at` or `origin`), panels, and tracks in
    /// panels.
    fn eachPlaced(m: *Model, ctx: anytype, comptime f: fn (@TypeOf(ctx), CoreId) anyerror!void) anyerror!void {
        for (m.spaces.items) |sp| {
            inline for (@typeInfo(Space).@"struct".field_names, @typeInfo(Space).@"struct".field_types) |fname, ftype| {
                if (comptime isItemList(ftype)) {
                    const T = @typeInfo(@FieldType(ftype, "items")).pointer.child;
                    if (comptime @hasDecl(T, "placed_on_core")) {
                        for (@field(sp, fname).items) |*it| try f(ctx, it.id);
                    }
                }
            }
        }
        for (m.panels.items) |*pn| {
            try f(ctx, pn.id);
            for (pn.regions.items) |*r| try f(ctx, r.id);
        }
    }

    /// Object `uid`'s position in its parent's frame (`logic.places`;
    /// none recorded: the origin).
    pub fn placeOf(m: *const Model, uid: CoreId) geom.Point {
        const p = m.logic.places.get(uid) orelse return .{ .x = 0, .y = 0 };
        return .{ .x = p.x, .y = p.y };
    }

    /// Object `it`'s position (it has a `uid`).
    pub fn posOf(m: *const Model, it: anytype) geom.Point {
        return m.placeOf(it.id);
    }

    /// Object `it`'s name (`logic.names`, by its core ID; "" for none).
    pub fn nameOf(m: *const Model, it: anytype) []const u8 {
        const T = switch (@typeInfo(@TypeOf(it))) {
            .pointer => |p| p.child,
            else => @TypeOf(it),
        };
        // A kind whose name is still a field of its own.
        if (comptime @hasField(T, "name")) return it.name;
        return m.logic.names.get(it.id) orelse "";
    }

    /// Names object `it` (a pointer to it) `s`, giving it its core ID
    /// first when it has none yet (one just made). Within an action.
    pub fn nameItem(m: *Model, it: anytype, s: []const u8) Allocator.Error!void {
        if (comptime @typeInfo(@typeInfo(@TypeOf(it)).pointer.child) == .pointer) return m.nameItem(it.*, s);
        if (it.id == .none) it.id = CoreId.fresh();
        try m.setName(it.id, s);
    }

    /// Renames object `uid` (a style, a sketch, a tile prototype …: any
    /// object with a core ID) `name`: the action.
    pub fn renameObject(m: *Model, uid: CoreId, name: []const u8) Error!void {
        if (uid == .none) return error.BadValue;
        try m.setName(uid, name);
        m.revision += 1;
    }

    /// Names object `uid` `s` (`logic.names`). Within an action.
    pub fn setName(m: *Model, uid: CoreId, s: []const u8) Allocator.Error!void {
        if (uid == .none) return;
        m.logic.names.set(m.a(), uid, s) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => {},
        };
    }

    /// Sets object `uid`'s position (`logic.places`). Within an action.
    pub fn setPlace(m: *Model, uid: CoreId, at: geom.Point) Allocator.Error!void {
        if (uid == .none) return;
        m.logic.places.set(m.a(), uid, .{ .x = at.x, .y = at.y }) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => {},
        };
    }

    /// The objects whose position is still a field of their own write it
    /// to `logic.places`; entries of objects gone are taken out: after
    /// every action, and before writing.
    pub fn syncPlaces(m: *Model) Allocator.Error!void {
        const gpa = m.arena.child_allocator;
        var present: std.AutoHashMapUnmanaged(CoreId, void) = .empty;
        defer present.deinit(gpa);
        m.eachPlaced(.{ m, &present }, struct {
            fn f(c: struct { *Model, *std.AutoHashMapUnmanaged(CoreId, void) }, uid: CoreId) anyerror!void {
                if (uid == .none) return;
                try c[1].put(c[0].arena.child_allocator, uid, {});
            }
        }.f) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else unreachable;
        var gone: std.ArrayList(CoreId) = .empty;
        defer gone.deinit(gpa);
        var it = m.logic.places.iterator();
        while (it.next()) |e| if (!present.contains(e.key_ptr.*)) try gone.append(gpa, e.key_ptr.*);
        for (gone.items) |id| m.logic.places.clear(id) catch {};
    }

    /// Calls `f(ctx, uid, name)` for every object with a name
    /// and a core ID: spaces, layers, panels, tracks and what spaces hold.
    fn eachNamed(m: *Model, ctx: anytype, comptime f: anytype) anyerror!void {
        const one = struct {
            fn g(c: anytype, it_: anytype) anyerror!void {
                const it = itemOf(it_);
                const T = @TypeOf(it.*);
                if (comptime @hasDecl(T, "named_on_core") and @hasField(T, "id")) try f(c, it.id, if (comptime @hasField(T, "name")) &it.name else null);
            }
        }.g;
        for (m.spaces.items) |sp| {
            try one(ctx, sp);
            for (sp.layers.items) |*l| try one(ctx, l);
            inline for (@typeInfo(Space).@"struct".field_names, @typeInfo(Space).@"struct".field_types) |fname, ftype| {
                if (comptime isItemList(ftype)) for (@field(sp, fname).items) |*it| try one(ctx, it);
            }
        }
        for (m.panels.items) |*pn| {
            try one(ctx, pn);
            for (pn.regions.items) |*r| try one(ctx, r);
            for (pn.tables.items) |*t| try one(ctx, t);
            for (pn.grids.items) |*g| try one(ctx, g);
        }
        inline for (top_named) |fname| for (@field(m, fname).items) |*it| try one(ctx, it);
    }

    /// The document's own lists of named objects outside spaces: styles,
    /// colours, templates, sketches, figures, tile prototypes.
    pub const top_named = .{ "styles", "paragraph_styles", "stroke_styles", "connector_styles", "fill_styles", "colours", "templates", "sketches", "figures", "prototypes" };

    /// The objects' `name` fields written to `logic.names` (and names of
    /// objects gone taken out): after every action (end of `syncLogic`).
    pub fn syncNames(m: *Model) Allocator.Error!void {
        const gpa = m.arena.child_allocator;
        var present: std.AutoHashMapUnmanaged(CoreId, void) = .empty;
        defer present.deinit(gpa);
        m.eachNamed(.{ m, &present }, struct {
            fn f(c: struct { *Model, *std.AutoHashMapUnmanaged(CoreId, void) }, uid: CoreId, name: ?*[]const u8) anyerror!void {
                if (uid == .none) return;
                try c[1].put(c[0].arena.child_allocator, uid, {});
                // A kind with no name field of its own is named on core
                // only (by its actions).
                if (name) |n| try c[0].logic.names.set(c[0].a(), uid, n.*);
            }
        }.f) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else unreachable;
        var gone: std.ArrayList(CoreId) = .empty;
        defer gone.deinit(gpa);
        var it = m.logic.names.iterator();
        while (it.next()) |e| if (!present.contains(e.key_ptr.*)) try gone.append(gpa, e.key_ptr.*);
        for (gone.items) |id| m.logic.names.clear(m.a(), id) catch {};
    }

    /// An object of space `sp` in `logic`: added on the base layer if new
    /// (`admit` puts what an action makes on its layer), moved there if
    /// `logic` has it in another space.
    fn placeInLogic(m: *Model, sp: *const Space, uid: CoreId, kind: LogicKind) Allocator.Error!void {
        if (uid == .none) return;
        const lg = &m.logic.s;
        if (lg.layerOf(uid)) |cur| {
            if (lg.spaceOfLayer(cur) == sp.id) return;
            const to = (sp.layers.items[sp.layerIndex(.none) orelse return]).id;
            lg.move(m.a(), uid, to, @intCast(lg.membersOf(to).?.len())) catch |e| return logicFailed(e);
            return;
        }
        try m.addToLogic(m.a(), sp, .none, uid, kind);
    }

    /// What an action has just made in space `space` (its record's `uid`
    /// field, given here if it has none) put on layer `layer` (`.none`:
    /// the base layer): the store is where an object's layer is kept.
    pub fn admit(m: *Model, space: usize, uid: *CoreId, layer: ObjectId) Allocator.Error!void {
        _ = try m.giveIds();
        try m.syncLogic();
        try m.putOnLayer(space, uid.*, layer);
    }

    /// The layer of space `space` object `uid` is on (`.none`: the base
    /// layer), as `logic` has it.
    pub fn layerOf(m: *const Model, space: usize, uid: CoreId) ObjectId {
        if (space >= m.spaces.items.len) return .none;
        return layerFor(m.spaces.items[space], m.logic.s.layerOf(uid));
    }

    /// The layer panel `pi` is on (`.none`: the base layer).
    pub fn panelLayer(m: *const Model, pi: usize) ObjectId {
        const pn = m.panels.items[pi];
        return m.layerOf(m.spaceIndex(pn.space) orelse return .none, pn.id);
    }

    /// Puts object `uid` of space `space` on layer `layer` (`.none`: the
    /// base layer), in `logic`, at the top of the layer's members.
    fn putOnLayer(m: *Model, space: usize, uid: CoreId, layer: ObjectId) Allocator.Error!void {
        const sp = m.spaces.items[space];
        const li = sp.layerIndex(layer) orelse return;
        const to = sp.layers.items[li].id;
        const lg = &m.logic.s;
        const cur = lg.layerOf(uid) orelse return; // new: added from its field
        if (cur == to or lg.spaceOfLayer(to) == null) return;
        lg.move(m.a(), uid, to, @intCast(lg.membersOf(to).?.len())) catch |e| return logicFailed(e);
    }

    /// On opening: the layer order of each space and every object's layer
    /// as `logic`, read from the file, has them.
    pub fn layersFromLogic(m: *Model) void {
        const lg = &m.logic.s;
        for (m.spaces.items) |sp| {
            const seq = lg.layersOf(sp.id) orelse continue;
            // Its layers in the store's order; any it lacks stay above.
            var at: usize = 0;
            for (0..seq.len()) |i| {
                const want = seq.at(@intCast(i));
                for (sp.layers.items[at..], at..) |l, k| if (l.id == want) {
                    std.mem.swap(Layer, &sp.layers.items[at], &sp.layers.items[k]);
                    at += 1;
                    break;
                };
            }
        }
    }

    fn layerFor(sp: *const Space, uid: ?CoreId) ObjectId {
        const u = uid orelse return .none;
        for (sp.layers.items) |l| if (l.id == u) return if (l.id == sp.base_layer) .none else l.id;
        return .none;
    }

    /// Every object's look for a Graven that does not handle its kind
    /// (`Fallback`), made before writing. Kept as read for objects of
    /// kinds this one does not know.
    pub fn makeFallbacks(m: *Model) Allocator.Error!void {
        const al = m.a();
        for (m.spaces.items, 0..) |sp, si| {
            inline for (@typeInfo(Space).@"struct".field_names, @typeInfo(Space).@"struct".field_types) |fname, ftype| {
                if (comptime isItemList(ftype)) {
                    for (@field(sp, fname).items) |*it| try m.logic.fallback.put(al, it.id, .{ .extent = m.extentIn(si, it) });
                }
            }
        }
        for (m.panels.items) |*pn| try m.logic.fallback.put(al, pn.id, .{ .extent = m.extentIn(m.spaceIndex(pn.space) orelse 0, pn) });
    }

    /// Where an app that draws what the model alone cannot measure (an
    /// inset's window, a sketch's ink, an extension's result, a table's
    /// rows) says an object of space `space` lies, for its fallback extent:
    /// null where it does not know. The GUI sets it; the CLI has none.
    pub var extent_hook: ?*const fn (m: *const Model, space: usize, uid: CoreId) ?geom.Box = null;

    /// The extent of object `it` of space `space`: what `extent_hook`
    /// measures, else from its record (a corner and a size, its own
    /// `bounds`, a construction line infinite along it, a reference
    /// plane's square seen from above, a grid's instances, a group's
    /// members, a table's width with its rows unbounded below). What none
    /// of those gives is `everywhere` (docs/data-model.md lists them).
    fn extentIn(m: *const Model, space: usize, it: anytype) Extent {
        const T = @TypeOf(it.*);
        if (extent_hook) |h| if (h(m, space, it.id)) |b| if (!b.isEmpty()) return .of(b);
        const inf = std.math.inf(f64);
        if (T == RefPlane) {
            var b: geom.Box = .empty;
            for ([_]f64{ -0.5, 0.5 }) |u| for ([_]f64{ -0.5, 0.5 }) |v| {
                const x = it.origin[0] + (u * it.x[0] + v * it.y[0]) * it.size;
                const y = it.origin[1] + (u * it.x[1] + v * it.y[1]) * it.size;
                b = b.join(.{ .x0 = x, .y0 = y, .x1 = x, .y1 = y });
            };
            return .of(b);
        }
        if (T == Grid) {
            const gi = for (m.spaces.items[space].grids.items, 0..) |g, k| {
                if (g.id == it.id) break k;
            } else return .everywhere;
            var b: geom.Box = .empty;
            for (0..it.instances.items.len) |ii| if (m.instanceBox(.{ .space = space }, gi, ii)) |ib| {
                b = b.join(ib);
            };
            return if (b.isEmpty()) .everywhere else .of(b);
        }
        if (T == Group) {
            var b: geom.Box = .empty;
            for (it.members.items) |id| if (m.boxOfId(space, id)) |mb| {
                b = b.join(mb);
            };
            return if (b.isEmpty()) .everywhere else .of(b);
        }
        if (T == CanvasTable) return .{
            .x0 = .{ .at = .ofMm(m.posOf(it).x) },
            .x1 = .{ .at = .ofMm(m.posOf(it).x + it.width) },
            .y0 = .{ .at = .ofMm(-inf) },
            .y1 = .{ .at = .ofMm(inf) },
        };
        if (T == Guide) {
            const at = m.placeOf(it.id);
            const c = @cos(it.angle * std.math.pi / 180.0);
            const sn = @sin(it.angle * std.math.pi / 180.0);
            const flat = @abs(sn) < 1e-12;
            const upright = @abs(c) < 1e-12;
            return .{
                .x0 = .{ .at = .ofMm(if (upright) at.x else -inf) },
                .x1 = .{ .at = .ofMm(if (upright) at.x else inf) },
                .y0 = .{ .at = .ofMm(if (flat) at.y else -inf) },
                .y1 = .{ .at = .ofMm(if (flat) at.y else inf) },
            };
        }
        return if (m.boundsOf(it)) |b| Extent.of(b) else .everywhere;
    }

    /// The box an object of space `space` (a group's member) takes, from
    /// its record: a panel, a content layout, an image, a placed figure or
    /// model, or a group of them.
    fn boxOfId(m: *const Model, space: usize, id: ObjectId) ?geom.Box {
        for (m.panels.items) |p| if (p.id == id) return p.box(m.posOf(p));
        const sp = m.spaces.items[space];
        for (sp.regions.items) |r| if (r.id == id) return r.bounds(m.posOf(r));
        for (sp.images.items) |x| if (x.id == id) return x.box(m.posOf(x));
        for (sp.figure_places.items) |x| if (x.id == id) return x.box(m.posOf(x));
        for (sp.models.items) |x| if (x.id == id) return x.bounds(m.posOf(x));
        for (sp.groups.items) |g| if (g.id == id) {
            var b: geom.Box = .empty;
            for (g.members.items) |mid| if (mid != id) if (m.boxOfId(space, mid)) |mb| {
                b = b.join(mb);
            };
            return if (b.isEmpty()) null else b;
        };
        return null;
    }

    fn boundsOf(m: *const Model, it: anytype) ?geom.Box {
        const T = @TypeOf(it.*);
        if (comptime @hasDecl(T, "bounds") and @typeInfo(@TypeOf(T.bounds)) == .@"fn") {
            return if (comptime @typeInfo(@TypeOf(T.bounds)).@"fn".param_types.len == 2) it.bounds(m.posOf(it)) else it.bounds();
        }
        if (comptime @hasField(T, "w") and @hasField(T, "h") and @FieldType(T, "w") == f64 and @FieldType(T, "h") == f64) {
            const at: ?geom.Point = if (comptime @hasField(T, "at") and @FieldType(T, "at") == geom.Point) it.at else if (comptime @hasField(T, "origin") and @FieldType(T, "origin") == geom.Point) it.origin else if (comptime @hasField(T, "old_at") or @hasField(T, "old_origin")) m.posOf(it) else null;
            if (at) |p| return .{ .x0 = p.x, .y0 = p.y, .x1 = p.x + it.w, .y1 = p.y + it.h };
        }
        return null;
    }

    /// On opening: moves an older Graven made to objects whose kind it did
    /// not handle (`Fallback.moved`), applied to the objects, then
    /// cleared. Whether any were.
    pub fn applyPendingMoves(m: *Model) bool {
        var any = false;
        for (m.spaces.items) |sp| {
            inline for (@typeInfo(Space).@"struct".field_names, @typeInfo(Space).@"struct".field_types) |fname, ftype| {
                if (comptime isItemList(ftype)) {
                    for (@field(sp, fname).items) |*it| any = m.applyPendingMove(it) or any;
                }
            }
        }
        for (m.panels.items) |*pn| any = m.applyPendingMove(pn) or any;
        return any;
    }

    fn applyPendingMove(m: *Model, it: anytype) bool {
        const fb = m.logic.fallback.getPtr(it.id) orelse return false;
        if (fb.moved.isZero()) return false;
        const d = fb.moved.mm();
        const T = @TypeOf(it.*);
        if (comptime @hasField(T, "at") and @FieldType(T, "at") == geom.Point) {
            it.at = .{ .x = it.at.x + d.x, .y = it.at.y + d.y };
        } else if (comptime @hasField(T, "origin") and @FieldType(T, "origin") == geom.Point) {
            it.origin = .{ .x = it.origin.x + d.x, .y = it.origin.y + d.y };
        } else if (m.logic.places.get(it.id)) |at| {
            m.setPlace(it.id, .{ .x = at.x + d.x, .y = at.y + d.y }) catch return false;
        } else return false; // no position of its own to move: kept
        fb.moved = .{};
        return true;
    }

    fn addToLogic(m: *Model, al: Allocator, sp: *const Space, on: ObjectId, uid: CoreId, kind: LogicKind) Allocator.Error!void {
        const li = sp.layerIndex(on) orelse sp.layerIndex(.none) orelse return;
        const layer = sp.layers.items[li].id;
        const n = (m.logic.s.membersOf(layer) orelse return).len();
        m.logic.s.add(al, layer, n, uid, kind) catch |e| return logicFailed(e);
    }

    fn logicFailed(e: Logic.Error) Allocator.Error {
        return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            // The document's own lists can't break the store's rules once
            // `giveIds` has run: a bug if they do.
            else => std.debug.panic("syncLogic: {t}", .{e}),
        };
    }

    fn isItemList(comptime T: type) bool {
        if (@typeInfo(T) != .@"struct" or !@hasField(T, "items") or !@hasField(T, "capacity")) return false;
        const It = @typeInfo(@FieldType(T, "items")).pointer.child;
        return It != Layer and @typeInfo(It) == .@"struct" and @hasField(It, "id");
    }

    pub fn newId(m: *Model) ObjectId {
        _ = m;
        return .fresh();
    }

    /// The canvas, as a parent, if the document is a canvas.
    pub fn canvas(m: *const Model) ?Parent {
        return .{ .space = m.canvasIndex() orelse return null };
    }

    /// The content layouts (tracks and regions) in `parent`.
    pub fn regionsIn(m: *const Model, parent: Parent) []TileRegion {
        return switch (parent) {
            .space => |i| m.spaces.items[i].regions.items,
            .panel => |i| m.panels.items[i].regions.items,
        };
    }

    /// `parent`'s tables (plan 4).
    pub fn tablesIn(m: *const Model, parent: Parent) []CanvasTable {
        return switch (parent) {
            .space => |i| m.spaces.items[i].tables.items,
            .panel => |i| m.panels.items[i].tables.items,
        };
    }

    fn tableList(m: *Model, parent: Parent) *std.ArrayList(CanvasTable) {
        return switch (parent) {
            .space => |i| &m.spaces.items[i].tables,
            .panel => |i| &m.panels.items[i].tables,
        };
    }

    /// A table on `parent` mirroring sheet `sheet` (all its rows, its
    /// columns from the names on), its top-left corner at `origin`,
    /// `width` wide, rules in pen `pen` (none: no rules).
    pub fn addCanvasTable(m: *Model, parent: Parent, name: []const u8, origin: geom.Point, width: f64, sheet: ObjectId, style: StyleId, pen: ObjectId) Error!ObjectId {
        if (m.sheetToRead(sheet) == null) return error.NoSuchObject;
        if (!(width > 0)) return error.BadSize;
        const id = m.newId();
        const uid = id;
        try m.setPlace(uid, origin);
        try m.setName(uid, name);
        try m.tableList(parent).append(m.a(), .{
            .id = id,
            .width = width,
            .table = .{ .name = "", .pen = pen },
            .source = .{ .sheet = sheet },
            .style = style,
        });
        m.revision += 1;
        return id;
    }

    /// Sets table `id` on `parent` to `to` (its ID kept).
    pub fn setCanvasTable(m: *Model, parent: Parent, id: ObjectId, to: CanvasTable, origin: geom.Point, name: []const u8) Error!void {
        const al = m.a();
        for (m.tableList(parent).items) |*t| if (t.id == id) {
            const uid = t.id;
            t.* = to;
            t.id = uid;
            if (t.id == .none) _ = try m.giveIds();
            try m.setPlace(t.id, origin);
            t.id = id;
            try m.setName(t.id, name);
            t.table.columns = try al.dupe(TableColumn, to.table.columns);
            t.table.rows = try al.dupe(f64, to.table.rows);
            t.alignments = try al.dupe(Align, to.alignments);
            m.revision += 1;
            return;
        };
        return error.NoSuchObject;
    }

    /// Removes table `id` from `parent`.
    pub fn removeCanvasTable(m: *Model, parent: Parent, id: ObjectId) Error!void {
        const list = m.tableList(parent);
        for (list.items, 0..) |t, i| if (t.id == id) {
            _ = list.orderedRemove(i);
            m.revision += 1;
            return;
        };
        return error.NoSuchObject;
    }

    /// The list of `parent`'s content layouts, to add to or take from.
    pub fn regionList(m: *Model, parent: Parent) *std.ArrayList(TileRegion) {
        return switch (parent) {
            .space => |i| &m.spaces.items[i].regions,
            .panel => |i| &m.panels.items[i].regions,
        };
    }

    /// The grids in `parent`.
    /// After reading a file: arrays' and panels' own construction has its
    /// groups' member lists made again (they are not written).
    pub fn rebuildConstructionGroups(m: *Model) Error!void {
        for (m.spaces.items) |sp| for (sp.grids.items) |*g| {
            if (g.construction) |*c| try c.rebuildGroups(m.a());
        };
        for (m.panels.items) |*p| {
            for (p.grids.items) |*g| if (g.construction) |*c| try c.rebuildGroups(m.a());
            if (p.construction) |*c| try c.rebuildGroups(m.a());
        }
    }

    pub fn gridsIn(m: *const Model, parent: Parent) []Grid {
        return switch (parent) {
            .space => |i| m.spaces.items[i].grids.items,
            .panel => |i| m.panels.items[i].grids.items,
        };
    }

    pub fn gridList(m: *Model, parent: Parent) *std.ArrayList(Grid) {
        return switch (parent) {
            .space => |i| &m.spaces.items[i].grids,
            .panel => |i| &m.panels.items[i].grids,
        };
    }

    /// Line art in `parent`: a panel's; a workspace holds none.
    pub fn artIn(m: *const Model, parent: Parent) []PanelArt {
        return switch (parent) {
            .space => &.{},
            .panel => |i| m.panels.items[i].art.items,
        };
    }

    /// Whether `parent` still exists.
    pub fn hasParent(m: *const Model, parent: Parent) bool {
        return switch (parent) {
            .space => |i| i < m.spaces.items.len,
            .panel => |i| i < m.panels.items.len,
        };
    }

    /// The index of the space `parent` is in (a workspace is its own).
    pub fn spaceOfParent(m: *const Model, parent: Parent) usize {
        return switch (parent) {
            .space => |i| i,
            .panel => |i| m.spaceOf(i),
        };
    }

    /// Where `parent`'s frame origin sits in its space, mm: a panel's
    /// origin; a workspace's own (0, 0).
    pub fn parentOrigin(m: *const Model, parent: Parent) geom.Point {
        return switch (parent) {
            .space => .{ .x = 0, .y = 0 },
            .panel => |i| m.posOf(m.panels.items[i]),
        };
    }

    /// The object ID of `parent`.
    pub fn parentId(m: *const Model, parent: Parent) ObjectId {
        return switch (parent) {
            .space => |i| m.spaces.items[i].id,
            .panel => |i| m.panels.items[i].id,
        };
    }

    /// The parent whose ID is `id`.
    pub fn parentOfId(m: *const Model, id: ObjectId) ?Parent {
        if (m.spaceIndex(id)) |i| return .{ .space = i };
        if (m.panelIndex(id)) |i| return .{ .panel = i };
        return null;
    }

    /// `parent`'s name.
    pub fn parentName(m: *const Model, parent: Parent) []const u8 {
        return switch (parent) {
            .space => |i| m.nameOf(m.spaces.items[i]),
            .panel => |i| m.nameOf(m.panels.items[i]),
        };
    }

    /// Where names of `parent`'s content layouts and grids must be unique.
    pub fn containerOf(m: *const Model, parent: Parent) Container {
        return switch (parent) {
            .space => |i| .{ .space = m.spaces.items[i].id },
            .panel => |i| .{ .panel = i },
        };
    }

    /// How many parents there are: the spaces, then the panels (see
    /// `parentAt`).
    pub fn parentCount(m: *const Model) usize {
        return m.spaces.items.len + m.panels.items.len;
    }

    /// The `i`th parent, counting the spaces, then the panels.
    pub fn parentAt(m: *const Model, i: usize) Parent {
        return if (i < m.spaces.items.len) .{ .space = i } else .{ .panel = i - m.spaces.items.len };
    }

    /// The inverse of `parentAt`.
    pub fn parentSlot(m: *const Model, parent: Parent) usize {
        return switch (parent) {
            .space => |i| i,
            .panel => |i| m.spaces.items.len + i,
        };
    }

    /// Adds a frame: a space of its own, with `bound` (its own coordinates,
    /// mm) or none yet. Returns its index among the spaces.
    pub fn addFrame(m: *Model, name: []const u8, edge: ?geom.Box) Error!usize {
        if (m.canvasIndex() == null) return error.NoRoom;
        if (edge) |b| if (!(b.width() > 0 and b.height() > 0)) return error.BadSize;
        const sid = m.spaces.items.len;
        const id = m.newId();
        const owned = try m.a().dupe(u8, name);
        _ = try m.adopt("spaces", .{ .id = id, .bound = edge });
        try m.nameItem(m.spaces.items[m.spaces.items.len - 1], owned);
        try m.addBaseLayer(sid);
        m.revision += 1;
        return sid;
    }

    /// Marks a frame's name as the app's choice (Frame 2), not the user's.
    pub fn markFrameNameDefault(m: *Model, space: usize) Error!void {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        m.spaces.items[space].default_name = true;
        m.revision += 1;
    }

    /// Sets a frame's boundary, as Fit frame does with its contents'
    /// extents plus a margin.
    pub fn setFrameBound(m: *Model, space: usize, edge: geom.Box) Error!void {
        if (m.isCanvas(space) or space >= m.spaces.items.len) return error.NoSuchItem;
        if (!(edge.width() > 0 and edge.height() > 0)) return error.BadSize;
        m.spaces.items[space].bound = edge;
        m.revision += 1;
    }

    /// The index of the space a panel lives in (0 for a worksheet's
    /// panel, which has none).
    pub fn spaceOf(m: *const Model, panel: usize) usize {
        return m.spaceIndex(m.panels.items[panel].space) orelse 0;
    }

    /// The index of space `id`.
    pub fn spaceIndex(m: *const Model, id: ObjectId) ?usize {
        if (id == .none) return null;
        for (m.spaces.items, 0..) |sp, i| if (sp.id == id) return i;
        return null;
    }

    /// The index of panel `id`.
    pub fn panelIndex(m: *const Model, id: ObjectId) ?usize {
        if (id == .none) return null;
        for (m.panels.items, 0..) |p, i| if (p.id == id) return i;
        return null;
    }

    /// Whether panel `panel` lives in space `space` (by index).
    pub fn inSpace(m: *const Model, panel: usize, space: usize) bool {
        return space < m.spaces.items.len and m.panels.items[panel].space == m.spaces.items[space].id;
    }

    /// Where a name must be unique (see `names`): the objects of one
    /// container share one namespace, whatever their kind.
    pub const Container = union(enum) {
        /// The document's canvas and frames.
        spaces,
        /// A space's panels, content layouts, grids, layers, groups,
        /// views, images and sketch views (`.none`: a worksheet's panels).
        space: ObjectId,
        /// A panel's tracks and regions, grids and line art.
        panel: usize,
        /// A panel's fabrication layers.
        fab: usize,
        styles,
        paragraph_styles,
        prototypes,
        flows,
        sheets,
        sketches,
        figures,
        processes,
        materials,
        plans,
        stroke_styles,
        fill_styles,
        /// A prototype's slots.
        prototype: PrototypeId,
        /// A plan's operations.
        plan: ObjectId,
        /// Keys' designators (the document's, for now).
        keys,
    };

    /// Whether an object in container `c` is named `name`.
    pub fn nameTaken(m: *const Model, c: Container, name: []const u8) bool {
        const eq = std.mem.eql;
        switch (c) {
            .spaces => for (m.spaces.items) |sp| if (eq(u8, m.nameOf(sp), name)) return true,
            .space => |sid| {
                for (m.panels.items) |p| if (p.space == sid and eq(u8, m.nameOf(p), name)) return true;
                if (m.spaceIndex(sid)) |si| {
                    const sp = m.spaces.items[si].*;
                    for (sp.regions.items) |r| if (eq(u8, m.nameOf(r), name)) return true;
                    for (sp.grids.items) |g| if (eq(u8, m.nameOf(g), name)) return true;
                    for (sp.layers.items) |l| if (eq(u8, m.nameOf(l), name)) return true;
                    for (sp.groups.items) |g| if (eq(u8, m.nameOf(g), name)) return true;
                    for (sp.images.items) |im| if (eq(u8, m.nameOf(im), name)) return true;
                }
            },
            .panel => |pi| if (pi < m.panels.items.len) {
                const p = m.panels.items[pi];
                for (p.regions.items) |r| if (eq(u8, m.nameOf(r), name)) return true;
                for (p.grids.items) |g| if (eq(u8, m.nameOf(g), name)) return true;
                for (p.art.items) |a_| if (eq(u8, a_.name, name)) return true;
            },
            .fab => |pi| if (pi < m.panels.items.len) {
                for (m.panels.items[pi].fab.layers) |l| if (eq(u8, l.name, name)) return true;
            },
            .styles => for (m.styles.items) |st| if (eq(u8, m.nameOf(st), name)) return true,
            .paragraph_styles => for (m.paragraph_styles.items) |ps| if (eq(u8, m.nameOf(ps), name)) return true,
            .prototypes => for (m.prototypes.items) |pr| if (eq(u8, m.nameOf(pr), name)) return true,
            .flows => for (m.flows.items) |f| if (eq(u8, f.name, name)) return true,
            .sheets => for (m.sheets.items) |sh| if (eq(u8, sh.name, name)) return true,
            .sketches => for (m.sketches.items) |sk| if (eq(u8, m.nameOf(sk), name)) return true,
            .figures => for (m.figures.items) |f| if (eq(u8, m.nameOf(f), name)) return true,
            .processes => for (m.processes.items) |pr| if (eq(u8, pr.profile.name, name)) return true,
            .materials => for (m.materials.items) |mt| if (eq(u8, mt.material.name, name)) return true,
            .plans => for (m.plans.items) |pl| if (eq(u8, pl.name, name)) return true,
            .stroke_styles => for (m.stroke_styles.items) |st| if (eq(u8, m.nameOf(st), name)) return true,
            .fill_styles => for (m.fill_styles.items) |st| if (eq(u8, m.nameOf(st), name)) return true,
            .prototype => |id| if (m.protoIndex(id)) |k| {
                for (m.prototypes.items[k].tracks) |tt| if (eq(u8, tt.name, name)) return true;
            },
            .plan => |id| for (m.plans.items) |pl| if (pl.id == id) {
                for (pl.operations) |op| if (eq(u8, op.name, name)) return true;
            },
            .keys => return m.findTile(name) != null,
        }
        return false;
    }

    const Taken = struct {
        m: *const Model,
        c: Container,
        fn f(t: Taken, name: []const u8) bool {
            return t.m.nameTaken(t.c, name);
        }
    };

    /// A name Graven makes up in container `c`: `prefix` (an identifier)
    /// and the lowest number free there, into `buf` (Track1, Track2 …).
    pub fn freshName(m: *const Model, buf: []u8, c: Container, prefix: []const u8) []const u8 {
        return names.fresh(buf, prefix, Taken{ .m = m, .c = c }, Taken.f);
    }

    /// `name` made an identifier, itself when free in `c`, else numbered.
    pub fn freshOrSame(m: *const Model, buf: []u8, c: Container, name: []const u8, fallback: []const u8) []const u8 {
        var ib: [96]u8 = undefined;
        const id = names.identifier(&ib, name, fallback);
        return names.freshOrSame(buf, id, Taken{ .m = m, .c = c }, Taken.f);
    }

    /// What a name path reaches (see `resolve`).
    pub const Ref = union(enum) {
        space: usize,
        panel: usize,
        region: struct { parent: Parent, region: usize },
        grid: struct { parent: Parent, index: usize },
        art: struct { panel: usize, index: usize },
        tile: TileId,
        /// A document collection itself (Styles, Flows …).
        collection: Collection,
        style: ObjectId,
        paragraph_style: ObjectId,
        prototype: PrototypeId,
        flow: ObjectId,
        sheet: ObjectId,
        sketch: usize,
        figure: usize,
        process: ObjectId,
        material: ObjectId,
        plan: ObjectId,
        reference3d: usize,
    };

    pub const Collection = enum { styles, paragraph_styles, prototypes, flows, sheets, sketches, figures, processes, materials, plans, references3d };

    /// The collections' names in paths.
    pub const collection_names = [_]struct { []const u8, Collection }{
        .{ "Styles", .styles },       .{ "ParagraphStyles", .paragraph_styles }, .{ "Prototypes", .prototypes },
        .{ "Flows", .flows },         .{ "Sheets", .sheets },                    .{ "Sketches", .sketches },
        .{ "Processes", .processes }, .{ "Materials", .materials },              .{ "Plans", .plans },
        .{ "Figures", .figures },     .{ "3D models", .references3d },
    };

    /// The object a name path reaches: names joined by "." (a name that is
    /// not an identifier in double quotes), each found among the objects of
    /// the one before (see `Container`). It starts at a space (Canvas,
    /// Frame1), a panel (in any space, the canvas's first), a collection
    /// (Styles, Flows, Plans …), or a member of one by its name alone (a
    /// flow, a style …). Then: a panel's tracks, regions, grids and art; a
    /// track's or a flow's keys (by designator: keys are named within
    /// their flow); a collection's members. Null when nothing has the name.
    pub fn resolve(m: *const Model, path: []const u8) ?Ref {
        var parts: [16][]const u8 = undefined;
        const n = splitPath(path, &parts) orelse return null;
        if (n == 0) return null;
        var at: Ref = m.resolveFirst(parts[0]) orelse return null;
        for (parts[1..n]) |name| at = m.resolveIn(at, name) orelse return null;
        return at;
    }

    fn splitPath(path: []const u8, out: *[16][]const u8) ?usize {
        var n: usize = 0;
        var i: usize = 0;
        while (i < path.len) {
            if (n == out.len) return null;
            if (path[i] == '"') {
                const end = std.mem.indexOfScalarPos(u8, path, i + 1, '"') orelse return null;
                out[n] = path[i + 1 .. end];
                i = end + 1;
            } else {
                const end = std.mem.indexOfScalarPos(u8, path, i, '.') orelse path.len;
                out[n] = path[i..end];
                i = end;
            }
            n += 1;
            if (i < path.len) {
                if (path[i] != '.') return null;
                i += 1;
            }
        }
        return n;
    }

    fn resolveFirst(m: *const Model, name: []const u8) ?Ref {
        const eq = std.mem.eql;
        // A sketch's own space goes by its sketch's name, not its own.
        for (m.spaces.items, 0..) |sp, i| if (!sp.own() and eq(u8, m.nameOf(sp), name)) return .{ .space = i };
        for (m.panels.items, 0..) |p, i| if (eq(u8, m.nameOf(p), name)) return .{ .panel = i };
        for (collection_names) |c| if (eq(u8, c[0], name)) return .{ .collection = c[1] };
        for (collection_names) |c| if (m.resolveIn(.{ .collection = c[1] }, name)) |r| return r;
        return null;
    }

    fn resolveIn(m: *const Model, at: Ref, name: []const u8) ?Ref {
        const eq = std.mem.eql;
        switch (at) {
            .space => |si| {
                const sp = m.spaces.items[si].*;
                for (m.panels.items, 0..) |p, i| if (p.space == sp.id and eq(u8, m.nameOf(p), name)) return .{ .panel = i };
                for (sp.regions.items, 0..) |r, i| if (eq(u8, m.nameOf(r), name)) return .{ .region = .{ .parent = .{ .space = si }, .region = i } };
                for (sp.grids.items, 0..) |g, i| if (eq(u8, m.nameOf(g), name)) return .{ .grid = .{ .parent = .{ .space = si }, .index = i } };
                return null;
            },
            .panel => |pi| {
                const p = m.panels.items[pi];
                for (p.regions.items, 0..) |r, i| if (eq(u8, m.nameOf(r), name)) return .{ .region = .{ .parent = .{ .panel = pi }, .region = i } };
                for (p.grids.items, 0..) |g, i| if (eq(u8, m.nameOf(g), name)) return .{ .grid = .{ .parent = .{ .panel = pi }, .index = i } };
                for (p.art.items, 0..) |a_, i| if (eq(u8, a_.name, name)) return .{ .art = .{ .panel = pi, .index = i } };
                return null;
            },
            .region => |r| return m.keyInFlow(m.flowItems(r.parent, r.region), name),
            .flow => |id| {
                const fi = m.flowIndex(id) orelse return null;
                return m.keyInFlow(m.flows.items[fi].items.items, name);
            },
            .collection => |c| switch (c) {
                .styles => for (m.styles.items) |st| if (eq(u8, m.nameOf(st), name)) return .{ .style = st.id },
                .paragraph_styles => for (m.paragraph_styles.items) |ps| if (eq(u8, m.nameOf(ps), name)) return .{ .paragraph_style = ps.id },
                .prototypes => for (m.prototypes.items) |pr| if (eq(u8, m.nameOf(pr), name)) return .{ .prototype = pr.id },
                .flows => for (m.flows.items) |f| if (eq(u8, f.name, name)) return .{ .flow = f.id },
                .sheets => for (m.sheets.items) |sh| if (eq(u8, sh.name, name)) return .{ .sheet = sh.id },
                .sketches => for (m.sketches.items, 0..) |sk, i| if (eq(u8, m.nameOf(sk), name)) return .{ .sketch = i },
                .figures => for (m.figures.items, 0..) |f, i| if (eq(u8, m.nameOf(f), name)) return .{ .figure = i },
                .references3d => for (m.references3d.items, 0..) |r, i| if (eq(u8, r.name, name)) return .{ .reference3d = i },
                .processes => for (m.processes.items) |pr| if (eq(u8, pr.profile.name, name)) return .{ .process = pr.id },
                .materials => for (m.materials.items) |mt| if (eq(u8, mt.material.name, name)) return .{ .material = mt.id },
                .plans => for (m.plans.items) |pl| if (eq(u8, pl.name, name)) return .{ .plan = pl.id },
            },
            else => return null,
        }
        return null;
    }

    fn keyInFlow(m: *const Model, items: []const Item, name: []const u8) ?Ref {
        for (items) |item| if (item.tileOf()) |t| {
            if (m.tileIndex(t) == null) continue;
            const tl = m.tileConst(t);
            if (!tl.removed and std.mem.eql(u8, tl.designator, name)) return .{ .tile = t };
        };
        return null;
    }

    /// The first "<prefix>N" not yet used as a space name (Frame1).
    pub fn nextFrameName(m: *const Model, buf: []u8, prefix: []const u8) []const u8 {
        return m.freshName(buf, .spaces, prefix);
    }

    /// Where object `id` is now, if it exists (groups are not objects in
    /// panels: see `findGroup`).
    pub fn locate(m: *const Model, id: ObjectId) ?Member {
        if (id == .none) return null;
        for (m.spaces.items, 0..) |sp, si| {
            for (sp.regions.items, 0..) |r, i| if (r.id == id) return .{ .region = .{ .parent = .{ .space = si }, .index = i } };
        }
        for (m.panels.items, 0..) |p, pi| {
            if (p.id == id) return .{ .panel = pi };
            for (p.regions.items, 0..) |r, i| if (r.id == id) return .{ .region = .{ .parent = .{ .panel = pi }, .index = i } };
            for (p.art.items, 0..) |x, i| if (x.id == id) return .{ .art = .{ .panel = pi, .index = i } };
        }
        return null;
    }

    /// The ID of the object at `loc`.
    pub fn idAt(m: *const Model, loc: Member) ObjectId {
        return switch (loc) {
            .panel => |pi| m.panels.items[pi].id,
            .region => |l| m.regionsIn(l.parent)[l.index].id,
            .art => |l| m.panels.items[l.panel].art.items[l.index].id,
        };
    }

    /// The space and index of group `id`.
    pub fn findGroup(m: *const Model, id: ObjectId) ?struct { space: usize, index: usize } {
        for (m.spaces.items, 0..) |sp, si| {
            for (sp.groups.items, 0..) |g, gi| if (g.id == id) return .{ .space = si, .index = gi };
        }
        return null;
    }

    pub fn group(m: *const Model, id: ObjectId) ?*Group {
        const at = m.findGroup(id) orelse return null;
        return &m.spaces.items[at.space].groups.items[at.index];
    }

    /// The space an object or a group is in.
    pub fn spaceOfId(m: *const Model, id: ObjectId) ?usize {
        if (m.findGroup(id)) |at| return at.space;
        const loc = m.locate(id) orelse return null;
        return m.spaceOfParent(memberParent(loc));
    }

    /// The group directly holding `id` (an object or a group), if any.
    pub fn parentGroup(m: *const Model, id: ObjectId) ?ObjectId {
        for (m.spaces.items) |sp| for (sp.groups.items) |g| {
            for (g.members.items) |mb| if (mb == id) return g.id;
        };
        return null;
    }

    /// The outermost group holding `id`, or `id` itself when it is in none.
    pub fn topLevel(m: *const Model, id: ObjectId) ObjectId {
        var at = id;
        while (m.parentGroup(at)) |p| at = p;
        return at;
    }

    /// The objects `id` stands for: itself, or every object in the group
    /// and its nested groups, appended to `out`.
    pub fn leaves(m: *Model, id: ObjectId, out: *std.ArrayList(ObjectId)) Allocator.Error!void {
        if (m.group(id)) |g| {
            for (g.members.items) |mb| try m.leaves(mb, out);
        } else try out.append(m.a(), id);
    }

    /// Makes a group of `ids` (objects and groups of one space) where they
    /// are. Where they were members of a group, the new group takes their
    /// place in it. Returns the new group's ID.
    /// Puts each of objects `ids` at its box in `boxes` (each in its
    /// parent's frame): moved, and resized where its kind can be. The
    /// constraints are then solved, so what they bind goes back and what
    /// keeps to these follows.
    pub fn placeObjects(m: *Model, ids: []const ObjectId, boxes: []const geom.Box) Error!void {
        if (ids.len != boxes.len) return error.NoSuchObject;
        for (ids, boxes) |id, b| {
            if (!(b.width() >= 0 and b.height() >= 0)) return error.BadSize;
            if (!constrain_.setBox(m, id, b)) return error.NoSuchObject;
        }
        m.revision += 1;
    }

    pub fn makeGroup(m: *Model, ids: []const ObjectId, name: []const u8) Error!ObjectId {
        if (ids.len == 0) return error.NoSuchItem;
        const space = m.spaceOfId(ids[0]) orelse return error.NoSuchItem;
        for (ids) |id| if (m.spaceOfId(id) != space) return error.NoSuchItem;
        const gid = m.newId();
        var g: Group = .{ .id = gid };
        try m.nameItem(&g, name);
        try g.members.appendSlice(m.a(), ids);
        // Out of their old group, which holds the new one instead.
        const parent = m.parentGroup(ids[0]);
        for (ids) |id| m.dropMember(id);
        try m.spaces.items[space].groups.append(m.a(), g);
        if (parent) |p| if (m.group(p)) |pg| try pg.members.append(m.a(), gid);
        m.revision += 1;
        return gid;
    }

    /// Takes `id` out of whatever group holds it.
    fn dropMember(m: *Model, id: ObjectId) void {
        for (m.spaces.items) |sp| for (sp.groups.items) |*g| {
            var i: usize = 0;
            while (i < g.members.items.len) {
                if (g.members.items[i] == id) _ = g.members.orderedRemove(i) else i += 1;
            }
        };
    }

    /// Dissolves a group; its members stay where they are, and go to the
    /// group that held it, if any.
    pub fn ungroup(m: *Model, id: ObjectId) Error!void {
        const at = m.findGroup(id) orelse return error.NoSuchItem;
        const g = m.spaces.items[at.space].groups.orderedRemove(at.index);
        if (m.parentGroup(id)) |p| {
            m.dropMember(id);
            if (m.group(p)) |pg| try pg.members.appendSlice(m.a(), g.members.items);
        }
        m.revision += 1;
    }

    /// An object is gone: out of every group, and groups left empty go too.
    pub fn forget(m: *Model, id: ObjectId) void {
        m.dropMember(id);
        var again = true;
        while (again) {
            again = false;
            for (m.spaces.items) |sp| {
                var i: usize = 0;
                while (i < sp.groups.items.len) {
                    if (sp.groups.items[i].members.items.len == 0) {
                        const empty = sp.groups.orderedRemove(i);
                        m.dropMember(empty.id);
                        again = true;
                    } else i += 1;
                }
            }
        }
    }

    /// Moves every object of group `id` (nested groups included) by
    /// (`dx`, `dy`) mm.
    pub fn moveGroup(m: *Model, id: ObjectId, dx: f64, dy: f64) Error!void {
        if (m.group(id) == null) return error.NoSuchItem;
        var objs: std.ArrayList(ObjectId) = .empty;
        try m.leaves(id, &objs);
        for (objs.items) |oid| {
            const loc = m.locate(oid) orelse continue;
            switch (loc) {
                .panel => |pi| {
                    const o = m.posOf(m.panels.items[pi]);
                    try m.setPlace(m.panels.items[pi].id, .{ .x = o.x + dx, .y = o.y + dy });
                },
                .art => |l| {
                    const at = &m.panels.items[l.panel].art.items[l.index].at;
                    at.* = .{ .x = at.x + dx, .y = at.y + dy };
                },
                .region => |l| {
                    const rg = m.regionsIn(l.parent)[l.index];
                    const o = m.posOf(rg);
                    try m.setPlace(rg.id, .{ .x = o.x + dx, .y = o.y + dy });
                },
            }
        }
        m.revision += 1;
    }

    /// Moves `ids` (objects and groups, all of one space) into space
    /// `dest`, keeping their coordinates: panels change space, content
    /// layouts move onto `dest`, and groups
    /// go with their members. They arrive as one new group named
    /// "from <source>", whose ID is returned. (Once constraints exist, the
    /// constraint group comes too, and constraints reaching outside it are
    /// dropped and listed.)
    pub fn moveToSpace(m: *Model, ids: []const ObjectId, dest: usize) Error!ObjectId {
        return m.transfer(ids, dest, false);
    }

    /// As `moveToSpace`, with copies (new IDs): the originals stay where
    /// they were.
    pub fn copyToSpace(m: *Model, ids: []const ObjectId, dest: usize) Error!ObjectId {
        return m.transfer(ids, dest, true);
    }

    fn transfer(m: *Model, ids: []const ObjectId, dest: usize, copy: bool) Error!ObjectId {
        if (dest >= m.spaces.items.len or ids.len == 0) return error.NoSuchItem;
        const from = m.spaceOfId(ids[0]) orelse return error.NoSuchItem;
        for (ids) |id| if (m.spaceOfId(id) != from) return error.NoSuchItem;
        if (from == dest and !copy) return error.NoSuchItem;
        var name_buf: [96]u8 = undefined;
        const gname = std.fmt.bufPrint(&name_buf, "from {s}", .{m.nameOf(m.spaces.items[from])}) catch "moved";

        // The constraint group: what is constrained to anything going comes
        // too (and what is constrained to that), so the layout holds.
        var going: std.ArrayList(ObjectId) = .empty;
        for (ids) |id| try m.constrainedLeaves(id, &going);
        var all: std.ArrayList(ObjectId) = .empty;
        try all.appendSlice(m.a(), ids);
        var grew = true;
        while (grew) {
            grew = false;
            for (m.constraints.items) |c| {
                // A set of peers: any member going takes them all.
                if (c.isSet()) {
                    const any = for (c.peers.items) |x| {
                        if (std.mem.indexOfScalar(ObjectId, going.items, x) != null) break true;
                    } else false;
                    if (!any) continue;
                    for (c.peers.items) |x| {
                        if (std.mem.indexOfScalar(ObjectId, going.items, x) != null) continue;
                        if (m.spaceOfId(x) != from) continue;
                        const top = m.topLevel(x);
                        try all.append(m.a(), top);
                        try m.constrainedLeaves(top, &going);
                        grew = true;
                    }
                    continue;
                }
                if (c.b.object == .none or std.mem.indexOfScalar(ObjectId, going.items, c.b.object) == null) continue;
                if (std.mem.indexOfScalar(ObjectId, going.items, c.a.object) != null) continue;
                if (m.spaceOfId(c.a.object) != from) continue;
                const top = m.topLevel(c.a.object);
                try all.append(m.a(), top);
                try m.constrainedLeaves(top, &going);
                grew = true;
            }
        }

        var pairs: std.ArrayList([2]ObjectId) = .empty;
        var arrived: std.ArrayList(ObjectId) = .empty;
        for (all.items) |id| try arrived.append(m.a(), try m.carry(id, dest, copy, &pairs));
        // Moved out of the source: out of its groups too.
        if (!copy) for (all.items) |id| m.dropMember(id);

        if (copy) {
            // Copies keep the constraints among them (and on their parent);
            // one on something not copied stays with the original only.
            const n = m.constraints.items.len;
            for (0..n) |ci| {
                const c = m.constraints.items[ci];
                // A set: its copied members, as a set of their own.
                if (c.isSet()) {
                    var peers: std.ArrayList(ObjectId) = .empty;
                    for (c.peers.items) |x| if (pairOf(pairs.items, x)) |nx| try peers.append(m.a(), nx);
                    if (peers.items.len < 2) continue;
                    var cc = c;
                    cc.id = m.newId();
                    cc.peers = peers;
                    try m.constraints.append(m.a(), cc);
                    continue;
                }
                const na = pairOf(pairs.items, c.a.object) orelse continue;
                const nb: ObjectId = if (c.b.object == .none) .none else pairOf(pairs.items, c.b.object) orelse continue;
                var cc = c;
                cc.id = m.newId();
                cc.a.object = na;
                cc.b.object = nb;
                try m.constraints.append(m.a(), cc);
            }
        } else {
            // What moved keeps to nothing left behind: those constraints go
            // (undo brings them back), and the objects keep their places.
            var k: usize = 0;
            while (k < m.constraints.items.len) {
                const c = m.constraints.items[k];
                // A set: members left behind leave it (with fewer than two
                // going, or staying, it holds nothing and goes).
                if (c.isSet()) {
                    var gone: usize = 0;
                    for (c.peers.items) |x| {
                        if (std.mem.indexOfScalar(ObjectId, going.items, x) != null) gone += 1;
                    }
                    if (gone == 0 or gone == c.peers.items.len) {
                        k += 1;
                        continue;
                    }
                    if (gone < 2) {
                        _ = m.constraints.orderedRemove(k);
                        continue;
                    }
                    const set = &m.constraints.items[k];
                    var w: usize = 0;
                    for (set.peers.items) |x| if (std.mem.indexOfScalar(ObjectId, going.items, x) != null) {
                        set.peers.items[w] = x;
                        w += 1;
                    };
                    set.peers.shrinkRetainingCapacity(w);
                    k += 1;
                    continue;
                }
                const a_goes = std.mem.indexOfScalar(ObjectId, going.items, c.a.object) != null;
                const b_goes = c.b.object == .none or std.mem.indexOfScalar(ObjectId, going.items, c.b.object) != null;
                if (a_goes != b_goes and !(c.b.object == .none and !a_goes)) {
                    _ = m.constraints.orderedRemove(k);
                } else k += 1;
            }
        }
        const gid = m.newId();
        var g: Group = .{ .id = gid };
        try m.nameItem(&g, gname);
        try g.members.appendSlice(m.a(), arrived.items);
        try m.spaces.items[dest].groups.append(m.a(), g);
        m.revision += 1;
        return gid;
    }

    /// The objects `id` stands for: itself; a group's members, nested; a
    /// panel and everything on it.
    fn constrainedLeaves(m: *Model, id: ObjectId, out: *std.ArrayList(ObjectId)) Allocator.Error!void {
        if (m.findGroup(id)) |at| {
            for (m.spaces.items[at.space].groups.items[at.index].members.items) |mb| try m.constrainedLeaves(mb, out);
            return;
        }
        try out.append(m.a(), id);
        for (m.panels.items) |p| if (p.id == id) {
            for (p.regions.items) |r| try out.append(m.a(), r.id);
            for (p.art.items) |x| try out.append(m.a(), x.id);
        };
    }

    fn pairOf(pairs: []const [2]ObjectId, id: ObjectId) ?ObjectId {
        for (pairs) |pr| if (pr[0] == id) return pr[1];
        return null;
    }

    /// Takes object or group `id` to space `dest` (a copy with new IDs when
    /// `copy`, each original and copy noted in `pairs`). Returns its ID
    /// there.
    fn carry(m: *Model, id: ObjectId, dest: usize, copy: bool, pairs: *std.ArrayList([2]ObjectId)) Error!ObjectId {
        if (m.findGroup(id)) |at| {
            const g = m.spaces.items[at.space].groups.items[at.index];
            var members: std.ArrayList(ObjectId) = .empty;
            for (g.members.items) |mb| try members.append(m.a(), try m.carry(mb, dest, copy, pairs));
            if (copy) {
                const nid = m.newId();
                try m.spaces.items[dest].groups.append(m.a(), .{ .id = nid, .members = members });
                try m.nameItem(&m.spaces.items[dest].groups.items[m.spaces.items[dest].groups.items.len - 1], m.nameOf(g));
                return nid;
            }
            // The group itself moves: out of the source's list, into dest's.
            const at2 = m.findGroup(id).?;
            var moved = m.spaces.items[at2.space].groups.orderedRemove(at2.index);
            moved.members = members;
            try m.spaces.items[dest].groups.append(m.a(), moved);
            return id;
        }
        const loc = m.locate(id) orelse return error.NoSuchItem;
        switch (loc) {
            // Line art is content: it goes only with its panel, never
            // loose onto a workspace.
            .art => return error.NoRoom,
            .region => |l| {
                const src = m.regionList(l.parent);
                const item = if (copy) try m.copyRegion(src.items[l.index]) else src.orderedRemove(l.index);
                try m.spaces.items[dest].regions.append(m.a(), item);
                try pairs.append(m.a(), .{ id, item.id });
                return item.id;
            },
            .panel => |pi| {
                const target = if (copy) try m.copyPanel(pi) else pi;
                m.panels.items[target].space = m.spaces.items[dest].id;
                // A copy's contents are in the same order as the original's.
                const orig = m.panels.items[pi];
                const got = m.panels.items[target];
                try pairs.append(m.a(), .{ orig.id, got.id });
                for (orig.regions.items, got.regions.items) |o, n| try pairs.append(m.a(), .{ o.id, n.id });
                for (orig.art.items, got.art.items) |o, n| try pairs.append(m.a(), .{ o.id, n.id });
                // Layers belong to their space: it lands on dest's base
                // layer (`syncLogic` moves it there).
                return m.panels.items[target].id;
            },
        }
    }

    fn memberParent(mb: Member) Parent {
        return switch (mb) {
            .panel => |pi| .{ .panel = pi },
            .region => |l| l.parent,
            .art => |l| .{ .panel = l.panel },
        };
    }

    /// A copy of a track, with copies of its tiles (new designators) and a
    /// new ID.
    fn copyRegion(m: *Model, r: TileRegion) Error!TileRegion {
        var c = r;
        // A copy has a flow of its own, with a copy of what the track's
        // flow holds when the track starts it (copies of a whole panel are
        // rejoined by `copyPanel`).
        const src = m.trackById(r.id);
        const own: []const Item = if (src) |t| m.ownItems(t.parent, t.region) else &.{};
        const src_flow: ?Flow = if (src) |t| (if (m.trackFlow(t.parent, t.region)) |f| f.* else null) else null;
        // An ID of its own (a copy is a new object), and a flow of its
        // own running through it.
        c.id = m.newId();
        try m.setPlace(c.id, m.posOf(r));
        try m.setName(c.id, m.nameOf(r));
        const fi = try m.newFlow(m.nameOf(r), .none);
        try m.flowPutTrack(fi, 0, c.id, c.id);
        c.flow = m.flows.items[fi].id;
        if (src_flow) |f| {
            m.flows.items[fi].indent = f.indent;
            if (own.len > 0 or m.firstOfFlow(src.?.parent, src.?.region)) m.flows.items[fi].paragraph = f.paragraph;
        }
        c.path = .empty;
        for (r.path.items) |cp| try c.path.append(m.a(), .{ .id = m.newId(), .along = cp.along, .across = cp.across });
        var items: std.ArrayList(Item) = .empty;
        for (own) |item| {
            var it = item;
            switch (item.what) {
                .tile => |tid| {
                    const t = m.tileConst(tid);
                    var buf: [64]u8 = undefined;
                    const prefix = if (m.proto(t.prototype).spacer) "B" else "T";
                    var copy_t = t.*;
                    copy_t.designator = m.nextDesignator(&buf, prefix);
                    it.what = .{ .tile = try m.addTile(copy_t) };
                },
                .run => |run| it.what.run.content = try m.a().dupe(u8, run.content),
                .table => |t| it.what.table = try t.dupe(m.a()),
                .hard_break, .paragraph => {},
            }
            try items.append(m.a(), it);
        }
        m.flows.items[fi].items = items;
        return c;
    }

    /// A copy of a panel, appended, with copies of its content, all with
    /// new IDs. Returns it.
    fn copyPanel(m: *Model, pi: usize) Error!usize {
        const p = m.panels.items[pi];
        var c = p;
        c.id = m.newId();
        // Its name (and place) come with its core ID: `giveIds` gives
        // the copy its own and copies them over.
        c.regions = .empty;
        c.art = .empty;
        for (p.regions.items) |r| try c.regions.append(m.a(), try m.copyRegion(r));
        // Its flows, among the copies: the copies of a flow's tracks on
        // the panel run through the flow of the first of them, in order.
        for (p.regions.items, 0..) |r, k| {
            const f = m.trackFlow(.{ .panel = pi }, k) orelse continue;
            // Only from the first of the flow's tracks on this panel.
            var first_it = f.trackIds();
            const first = while (first_it.next()) |id| {
                if (m.regionIndex(.{ .panel = pi }, id) != null) break id;
            } else continue;
            if (first != r.id) continue;
            const into = m.flowIndex(c.regions.items[k].flow).?;
            var track_it1 = f.trackIds();
            while (track_it1.next()) |id| {
                if (id == r.id) continue;
                const n = m.regionIndex(.{ .panel = pi }, id) orelse continue;
                const gone = c.regions.items[n].flow;
                try m.flowPutTrack(into, m.flows.items[into].trackCount(), c.regions.items[n].id, c.regions.items[n].id);
                c.regions.items[n].flow = m.flows.items[into].id;
                if (m.flowIndex(gone)) |gi| _ = m.flows.orderedRemove(gi);
            }
        }
        for (p.art.items) |pa| {
            var ca = pa;
            ca.id = m.newId();
            ca.shapes = try art_.dupeShapes(m.a(), pa.shapes, .{ .x = 0, .y = 0 });
            ca.prim = try art_.dupePrimitive(m.a(), pa.prim);
            try c.art.append(m.a(), ca);
        }
        if (p.edge) |e| {
            var ce = e;
            ce.shapes = try art_.dupeShapes(m.a(), e.shapes, .{ .x = 0, .y = 0 });
            ce.prim = try art_.dupePrimitive(m.a(), e.prim);
            c.edge = ce;
        }
        if (p.construction) |sk| c.construction = try sk.clone(m.a());
        try m.panels.append(m.a(), c);
        return m.panels.items.len - 1;
    }

    /// Changes the canvas's units: a conversion, so nothing moves or
    /// resizes; only how lengths are shown and typed changes.
    pub fn setCanvasUnits(m: *Model, units: Units) void {
        m.units = units;
        m.revision += 1;
    }

    pub fn addPanel(m: *Model, name: []const u8, w: f64, h: f64) Error!usize {
        return m.placePanel(name, .{ .w = w, .h = h }, .{ .x = 0, .y = 0 });
    }

    /// Adds a panel on the worksheet: its name, size, origin and whether
    /// the name is the app's choice are taken from `panel`.
    pub fn placePanel(m: *Model, name: []const u8, panel: Panel, origin: geom.Point) Error!usize {
        if (!(panel.w > 0 and panel.h > 0)) return error.BadSize;
        // It may hang past the sheet's edge (it is flagged), but not lie
        // off it.
        if (!m.gripsSheet(panel.box(origin))) return error.OffSheet;
        var p = panel;
        p.id = m.newId();
        try m.setPlace(p.id, origin);
        try m.setName(p.id, name);
        p.regions = .empty;
        p.art = .empty;
        // On a canvas, a panel given no space goes on the canvas.
        if (p.space == .none) if (m.canvasIndex()) |ci| {
            p.space = m.spaces.items[ci].id;
        };
        if (p.space != .none and m.spaceIndex(p.space) == null) return error.NoSuchItem;
        // A plain w × h panel is a promoted rectangle (the owner,
        // 2026-12-02), its construction its own.
        try m.ownRectOutline(&p);
        try m.panels.append(m.a(), p);
        m.revision += 1;
        return m.panels.items.len - 1;
    }

    /// Sets the worksheet's sheet. Panels keep their positions; one left
    /// partly off a smaller sheet is reported by the checks (drc.offSheet),
    /// not moved.
    pub fn setSheet(m: *Model, sheet: Sheet) Error!void {
        if (!(sheet.w > 0 and sheet.h > 0)) return error.BadSize;
        const old = m.sheet;
        m.sheet = sheet;
        // Size changes keep the worksheet's name and margins.
        m.sheet.name = old.name;
        m.sheet.default_name = old.default_name;
        m.sheet.margins = old.margins;
        m.sheet.default_margins = old.default_margins;
        m.sheet.units = old.units;
        m.sheet.default_units = old.default_units;
        m.sheet.ruler_origin = old.ruler_origin;
        m.sheet.default_ruler_origin = old.default_ruler_origin;
        m.revision += 1;
    }

    /// Sets the worksheet's margins, mm.
    pub fn setMargins(m: *Model, margins: Sides) Error!void {
        const ok = margins.left >= 0 and margins.right >= 0 and margins.top >= 0 and margins.bottom >= 0;
        if (!ok or margins.left + margins.right >= m.sheet.w or margins.top + margins.bottom >= m.sheet.h) return error.BadSize;
        m.sheet.margins = margins;
        m.sheet.default_margins = false;
        m.revision += 1;
    }

    /// Sets the corner the rulers count from.
    pub fn setRulerOrigin(m: *Model, origin: RulerOrigin) void {
        m.sheet.ruler_origin = origin;
        m.sheet.default_ruler_origin = false;
        m.revision += 1;
    }

    /// Sets the worksheet's units.
    pub fn setUnits(m: *Model, units: Units) void {
        m.sheet.units = units;
        m.sheet.default_units = false;
        m.revision += 1;
    }

    /// Names the worksheet.
    pub fn nameWorksheet(m: *Model, name: []const u8) Error!void {
        m.sheet.name = try m.a().dupe(u8, name);
        m.sheet.default_name = false;
        m.revision += 1;
    }

    /// Moves a panel on the worksheet.
    /// Moves a panel. Like tracks on a panel, it may hang past the sheet's
    /// edge, flagged, but a grip of it must stay on the sheet.
    pub fn movePanel(m: *Model, panel: usize, origin: geom.Point) Error!void {
        const p = m.panels.items[panel];
        if (!m.gripsSheet(p.box(origin))) return error.OffSheet;
        const was = m.posOf(p);
        if (p.id == .none) _ = try m.giveIds();
        try m.setPlace(m.panels.items[panel].id, origin);
        const dx = origin.x - was.x;
        const dy = origin.y - was.y;
        // Its own construction goes with it, and the shapes drawn on it.
        if (m.panels.items[panel].construction != null) {
            const sa = &m.panels.items[panel].sketch_at;
            sa.* = .{ .x = sa.x + dx, .y = sa.y + dy };
        }
        const pid = m.panels.items[panel].id;
        for (m.panels.items, 0..) |q, k| if (q.holder == pid and k != panel) {
            m.movePanel(k, .{ .x = m.posOf(q).x + dx, .y = m.posOf(q).y + dy }) catch {};
        };
        // Its arrays' sketches move with it (their views are in the space).
        const space = m.spaceOf(panel);
        if (space < m.spaces.items.len) for (m.panels.items[panel].grids.items) |g| {
            if (g.sketch == .none) continue;
            for (m.spaces.items[space].sketch_views.items) |*v| if (v.sketch == g.sketch) {
                const vat = m.posOf(v);
                try m.setPlace(v.id, .{ .x = vat.x + origin.x - was.x, .y = vat.y + origin.y - was.y });
            };
        };
        m.revision += 1;
    }

    /// Renames panel `panel`.
    /// The unit measurement `key` was given (see `MeasureUnit`), if any.
    pub fn measureUnit(m: *const Model, key: []const u8) ?units_.Unit {
        for (m.measure_units.items) |mu| if (std.mem.eql(u8, mu.key, key)) return mu.unit;
        return null;
    }

    /// Shows and takes measurement `key` in `unit` from now on (its value
    /// is unchanged: only how it reads).
    pub fn setMeasureUnit(m: *Model, key: []const u8, unit: units_.Unit) Error!void {
        if (key.len == 0) return error.BadValue;
        for (m.measure_units.items) |*mu| if (std.mem.eql(u8, mu.key, key)) {
            mu.unit = unit;
            m.revision += 1;
            return;
        };
        try m.measure_units.append(m.a(), .{ .key = try m.a().dupe(u8, key), .unit = unit });
        m.revision += 1;
    }

    pub fn renamePanel(m: *Model, panel: usize, name: []const u8) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        if (name.len == 0) return error.BadValue;
        try m.nameItem(&m.panels.items[panel], name);
        if (@hasField(Panel, "default_name")) m.panels.items[panel].default_name = false;
        m.revision += 1;
    }

    /// Sets a rectangular panel's size, mm (its origin, bottom left, stays
    /// put). A panel whose outline is drawn (an edge or a sketch) is sized
    /// by that, so it refuses.
    pub fn setPanelSize(m: *Model, panel: usize, w: f64, h: f64) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        if (!(w > 0) or !(h > 0)) return error.BadSize;
        const p = &m.panels.items[panel];
        // A shape sized by its parameters: its width and height applied.
        if (shapeSized(p.*)) {
            try m.setShapeParam(panel, "w", w);
            try m.setShapeParam(panel, "h", h);
            return;
        }
        if (p.edge != null or p.sketch != .none or p.construction != null) return error.BadSize;
        p.w = w;
        p.h = h;
        m.revision += 1;
    }

    /// Whether a panel complies: its outline on the sheet, and its ink area
    /// inside the sheet's ink area (its outline may reach into the sheet's
    /// margins).
    pub fn compliant(m: *const Model, panel: usize) bool {
        return m.compliantAt(panel, m.posOf(m.panels.items[panel]));
    }

    pub fn compliantAt(m: *const Model, panel: usize, origin: geom.Point) bool {
        if (!m.has_sheet) return true;
        const p = m.panels.items[panel];
        return m.onSheet(p.box(origin)) and within(p.inkArea(origin), m.sheet.inkArea());
    }

    /// Places line art on a panel; returns its index there.
    pub fn addArt(m: *Model, panel: usize, art: PanelArt) Error!usize {
        if (!(art.clearance >= 0)) return error.BadSize;
        var copy = art;
        copy.id = m.newId();
        copy.name = try m.a().dupe(u8, art.name);
        copy.shapes = try art_.dupeShapes(m.a(), art.shapes, .{ .x = 0, .y = 0 });
        copy.prim = try art_.dupePrimitive(m.a(), art.prim);
        const list = &m.panels.items[panel].art;
        try list.append(m.a(), copy);
        m.revision += 1;
        return list.items.len - 1;
    }

    /// Moves line art to `at` (panel frame, mm): what flows around it
    /// reflows.
    pub fn moveArt(m: *Model, panel: usize, index: usize, at: geom.Point) Error!void {
        const list = m.panels.items[panel].art.items;
        if (index >= list.len) return error.NoSuchItem;
        list[index].at = at;
        m.revision += 1;
    }

    /// Sets how what line art lies over flows around it.
    pub fn setArtWrap(m: *Model, panel: usize, index: usize, wrap: Wrap, clearance: f64) Error!void {
        const list = m.panels.items[panel].art.items;
        if (index >= list.len) return error.NoSuchItem;
        if (!(clearance >= 0)) return error.BadSize;
        list[index].wrap = wrap;
        list[index].clearance = clearance;
        m.revision += 1;
    }

    /// Sets line art's transform (rotate, skew, scale about its object
    /// origin), over its shapes as made: they are never changed by it.
    pub fn setArtTransform(m: *Model, panel: usize, index: usize, xf: geom.Transform) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        const list = m.panels.items[panel].art.items;
        if (index >= list.len) return error.NoSuchItem;
        if (!xf.valid()) return error.BadSize;
        list[index].xf = xf;
        m.revision += 1;
    }

    /// Chooses the point line art turns about, in its own frame (null: its
    /// centre). Its drawing is unchanged: what the transform does at the
    /// new point goes into its shift.
    pub fn setArtPivot(m: *Model, panel: usize, index: usize, pivot: ?geom.Point) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        const list = m.panels.items[panel].art.items;
        if (index >= list.len) return error.NoSuchItem;
        const pa = &list[index];
        const was = pa.pivotLocal();
        pa.pivot = pivot;
        const now = pa.pivotLocal();
        const d: geom.Point = .{ .x = now.x - was.x, .y = now.y - was.y };
        const ld = pa.xf.linear().apply(d);
        pa.shift.x += ld.x - d.x;
        pa.shift.y += ld.y - d.y;
        m.revision += 1;
    }

    /// Sets whether the tracks under line art flow around it (else only
    /// labels do).
    pub fn setArtWrapsTracks(m: *Model, panel: usize, index: usize, on: bool) Error!void {
        const list = m.panels.items[panel].art.items;
        if (index >= list.len) return error.NoSuchItem;
        list[index].wrap_tracks = on;
        m.revision += 1;
    }

    fn addBaseLayer(m: *Model, space: usize) Error!void {
        const id = m.newId();
        try m.spaces.items[space].layers.append(m.a(), .{ .id = id });
        try m.nameItem(&m.spaces.items[space].layers.items[m.spaces.items[space].layers.items.len - 1], "Layer1");
        m.spaces.items[space].base_layer = id;
    }

    /// Adds a layer at the top of space `space`'s stack; returns its index.
    pub fn addLayer(m: *Model, space: usize, name: []const u8) Error!usize {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        const list = &m.spaces.items[space].layers;
        try list.append(m.a(), .{ .id = m.newId() });
        try m.nameItem(&list.items[list.items.len - 1], name);
        m.revision += 1;
        return list.items.len - 1;
    }

    /// The first "LayerN" not yet used in space `space`.
    pub fn nextLayerName(m: *const Model, space: usize, buf: []u8) []const u8 {
        return m.freshName(buf, .{ .space = m.spaces.items[space].id }, "Layer");
    }

    /// Shows or hides editor layer `which` in space `space`, and places it
    /// with `below` of the space's layers under it (`maxInt`: on top).
    pub fn setOverlay(m: *Model, space: usize, which: Overlay, shown: bool, below: u16) Error!void {
        if (space >= m.spaces.items.len) return error.BadValue;
        m.spaces.items[space].overlays.set(which, .{ .shown = shown, .below = below });
        m.revision += 1;
    }

    /// Sets space `space`'s grid spacing, mm (0: adaptive).
    pub fn setGridSpacing(m: *Model, space: usize, spacing: f64) Error!void {
        if (space >= m.spaces.items.len) return error.BadValue;
        if (!(spacing >= 0) or !std.math.isFinite(spacing)) return error.BadSize;
        m.spaces.items[space].grid_spacing = spacing;
        m.revision += 1;
    }

    /// Layer `index` of space `space`'s look (`LogicStore.looks`).
    pub fn layerLook(m: *const Model, space: usize, index: usize) LayerLook {
        const l = m.spaces.items[space].layers.items[index];
        return m.logic.looks.get(l.id) orelse .{};
    }

    /// The look of the layer `id` names in space `space` (`.none`: its
    /// base layer).
    pub fn layerLookOf(m: *const Model, space: usize, id: ObjectId) LayerLook {
        const sp = m.spaces.items[space];
        const want = if (id == .none) sp.base_layer else id;
        const i = sp.layerIndex(want) orelse return .{};
        return m.layerLook(space, i);
    }

    /// Changes a layer's name and look (not its ID).
    pub fn setLayer(m: *Model, space: usize, index: usize, name: []const u8, look: LayerLook) Error!void {
        const list = m.spaces.items[space].layers.items;
        if (index >= list.len) return error.NoSuchLayer;
        if (!(look.opacity >= 0 and look.opacity <= 1)) return error.BadSize;
        if (!std.mem.eql(u8, name, m.nameOf(list[index]))) try m.nameItem(&list[index], name);
        _ = try m.giveIds();
        m.logic.looks.set(m.a(), list[index].id, look) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.NoSuchLayer,
        };
        m.revision += 1;
    }

    /// Moves a layer one place up (toward the top) or down the stack;
    /// returns its new index.
    pub fn moveLayer(m: *Model, space: usize, index: usize, up: bool) Error!usize {
        const list = m.spaces.items[space].layers.items;
        if (index >= list.len) return error.NoSuchLayer;
        const to = if (up) index + 1 else if (index == 0) return index else index - 1;
        if (to >= list.len) return index;
        if (m.logic.s.spaceOfLayer(list[index].id) != null)
            m.logic.s.moveLayer(m.a(), list[index].id, @intCast(to)) catch |e| return logicFailed(e);
        std.mem.swap(Layer, &list[index], &list[to]);
        m.revision += 1;
        return to;
    }

    /// Whether anything is on layer `index` of space `space`.
    pub fn layerUsed(m: *const Model, space: usize, index: usize) bool {
        const sp = m.spaces.items[space];
        const id = sp.layers.items[index].id;
        const base = id == sp.base_layer;
        // Content layouts and grids set on the workspace are on its base
        // layer.
        if (base and (sp.regions.items.len > 0 or sp.grids.items.len > 0)) return true;
        // Anything the store has on it, of any kind (one this Graven does
        // not know too).
        const ms = m.logic.s.membersOf(sp.layers.items[index].id) orelse return false;
        return ms.len() > 0;
    }

    /// Removes an empty layer that is not the base layer.
    pub fn removeLayer(m: *Model, space: usize, index: usize) Error!void {
        const sp = m.spaces.items[space];
        if (index >= sp.layers.items.len) return error.NoSuchLayer;
        // What is on it as the store has it now (an edit outside the
        // history may not have brought the store up to date).
        _ = try m.giveIds();
        try m.syncLogic();
        if (sp.layers.items[index].id == sp.base_layer or m.layerUsed(space, index)) return error.NoRoom;
        _ = sp.layers.orderedRemove(index);
        m.revision += 1;
    }

    /// Puts panel `panel` on layer `layer` of its space.
    pub fn setPanelLayer(m: *Model, panel: usize, layer: ObjectId) Error!void {
        const p = &m.panels.items[panel];
        if (m.spaces.items[m.spaceOf(panel)].layerIndex(layer) == null) return error.NoSuchLayer;
        try m.putOnLayer(m.spaceOf(panel), p.id, layer);
        m.revision += 1;
    }

    /// Moves an object of a kind this Graven does not handle by (`dx`,
    /// `dy`) mm: added to its pending move, in that move's own units, for
    /// a Graven that handles the kind to apply (Mnemopyx, 2026-12-16).
    pub fn moveUnhandled(m: *Model, id: CoreId, dx: f64, dy: f64) Error!void {
        if (m.logic.s.kindOf(id) != .unhandled) return error.NoSuchItem;
        const fb = m.logic.fallback.getPtr(id) orelse return error.NoSuchItem;
        fb.moved = .{ .x = fb.moved.x.plus(dx), .y = fb.moved.y.plus(dy) };
        m.revision += 1;
    }

    /// Puts an object of a kind this Graven does not handle on layer
    /// `layer` of space `space` (its top), as any object can be.
    pub fn setUnhandledLayer(m: *Model, space: usize, id: CoreId, layer: ObjectId) Error!void {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        if (m.logic.s.kindOf(id) != .unhandled) return error.NoSuchItem;
        if (m.spaces.items[space].layerIndex(layer) == null) return error.NoSuchLayer;
        try m.putOnLayer(space, id, layer);
        m.revision += 1;
    }

    /// Places image file `data` (its bytes, in `format`; `px_w` × `px_h`
    /// pixels) in space `space`, filling bounding box `box` (mm), on layer
    /// `layer` (Mnemopyx, 2026-12-16: the create action gives the box, the
    /// data and its length, and its format). The bytes are copied into the
    /// document. Returns its index among the space's images.
    pub fn addImage(m: *Model, space: usize, name: []const u8, data: []const u8, format: ImageFormat, px_w: u32, px_h: u32, box: geom.Box, layer: ObjectId) Error!usize {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        if (px_w == 0 or px_h == 0 or !(box.x1 > box.x0) or !(box.y1 > box.y0)) return error.BadSize;
        if (m.spaces.items[space].layerIndex(layer) == null) return error.NoSuchLayer;
        const list = &m.spaces.items[space].images;
        const uid = CoreId.fresh();
        try m.setPlace(uid, .{ .x = box.x0, .y = box.y0 });
        try m.setName(uid, name);
        try list.append(m.a(), .{
            .id = uid,
            .w = box.x1 - box.x0,
            .h = box.y1 - box.y0,
            .px_w = px_w,
            .px_h = px_h,
            .data = try m.a().dupe(u8, data),
            .format = format,
        });
        try m.admit(space, &list.items[list.items.len - 1].id, layer);
        m.revision += 1;
        return list.items.len - 1;
    }

    /// Sets an image's place, width (its height follows) and layer.
    pub fn setImage(m: *Model, space: usize, index: usize, at: geom.Point, w: f64, layer: ObjectId) Error!void {
        const list = m.spaces.items[space].images.items;
        if (index >= list.len) return error.NoSuchItem;
        if (!(w > 0)) return error.BadSize;
        if (m.spaces.items[space].layerIndex(layer) == null) return error.NoSuchLayer;
        const im = &list[index];
        if (im.id == .none) _ = try m.giveIds();
        try m.setPlace(im.id, at);
        im.h = w * @as(f64, @floatFromInt(im.px_h)) / @as(f64, @floatFromInt(im.px_w));
        im.w = w;
        try m.putOnLayer(space, im.id, layer);
        m.revision += 1;
    }

    /// A construction line in space `space` through `at` at `angle`
    /// degrees, named Guide1, Guide2 …; its index.
    pub fn addGuide(m: *Model, space: usize, at: geom.Point, angle: f64) Error!usize {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        if (!std.math.isFinite(angle) or !std.math.isFinite(at.x) or !std.math.isFinite(at.y)) return error.BadSize;
        const list = &m.spaces.items[space].guides;
        var nb: [32]u8 = undefined;
        var n: usize = 1;
        const name = while (true) : (n += 1) {
            const cand = std.fmt.bufPrint(&nb, "Guide{d}", .{n}) catch "Guide";
            const taken = for (list.items) |g| {
                if (std.mem.eql(u8, m.nameOf(g), cand)) break true;
            } else false;
            if (!taken) break cand;
        };
        var deg = @mod(angle, 180);
        if (deg < 0) deg += 180;
        const uid = CoreId.fresh();
        try list.append(m.a(), .{ .id = uid, .angle = deg });
        try m.nameItem(&list.items[list.items.len - 1], name);
        try m.setPlace(uid, at);
        m.revision += 1;
        return list.items.len - 1;
    }

    /// Construction line `index` of space `space` set: through `at`, at
    /// `angle` (horizontal and vertical locks set their own), held by `lock`.
    pub fn setGuide(m: *Model, space: usize, index: usize, at: geom.Point, angle: f64, lock: GuideLock) Error!void {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        const list = m.spaces.items[space].guides.items;
        if (index >= list.len) return error.NoSuchItem;
        if (!std.math.isFinite(angle) or !std.math.isFinite(at.x) or !std.math.isFinite(at.y)) return error.BadSize;
        const g = &list[index];
        if (g.id == .none) _ = try m.giveIds();
        try m.setPlace(g.id, at);
        g.lock = lock;
        var deg = @mod(angle, 180);
        if (deg < 0) deg += 180;
        g.angle = switch (lock) {
            .horizontal => 0,
            .vertical => 90,
            else => deg,
        };
        m.revision += 1;
    }

    pub fn removeGuide(m: *Model, space: usize, index: usize) Error!void {
        if (space >= m.spaces.items.len or index >= m.spaces.items[space].guides.items.len) return error.NoSuchItem;
        _ = m.spaces.items[space].guides.orderedRemove(index);
        m.revision += 1;
    }

    /// Places figure `figure` (its index) in space `space`, its ink's
    /// bottom-left corner at `at`, `w` mm wide (its height keeps the ink's
    /// proportions), on layer `layer`, named after the figure. Its index
    /// among the space's placements.
    pub fn placeFigure(m: *Model, space: usize, figure: usize, at: geom.Point, w: f64, layer: ObjectId) Error!usize {
        if (space >= m.spaces.items.len or figure >= m.figures.items.len) return error.NoSuchItem;
        if (!(w > 0)) return error.BadSize;
        if (m.spaces.items[space].layerIndex(layer) == null) return error.NoSuchLayer;
        const f = m.figures.items[figure];
        const fb = f.bounds();
        if (fb.isEmpty() or !(fb.width() > 0)) return error.BadSize;
        const list = &m.spaces.items[space].figure_places;
        const uid = CoreId.fresh();
        try m.setPlace(uid, at);
        try m.setName(uid, m.nameOf(f));
        try list.append(m.a(), .{
            .id = uid,
            .figure = f.id,
            .w = w,
            .h = w * fb.height() / fb.width(),
        });
        try m.admit(space, &list.items[list.items.len - 1].id, layer);
        m.revision += 1;
        return list.items.len - 1;
    }

    /// Sets a placement's ink corner, width (its height follows), margin
    /// and layer.
    pub fn setFigurePlace(m: *Model, space: usize, index: usize, at: geom.Point, w: f64, margin: f64, layer: ObjectId) Error!void {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        const list = m.spaces.items[space].figure_places.items;
        if (index >= list.len) return error.NoSuchItem;
        if (!(w > 0) or !(margin >= 0)) return error.BadSize;
        if (m.spaces.items[space].layerIndex(layer) == null) return error.NoSuchLayer;
        const fp = &list[index];
        fp.h = if (fp.w > 0) w * fp.h / fp.w else fp.h;
        fp.w = w;
        if (fp.id == .none) _ = try m.giveIds();
        try m.setPlace(fp.id, at);
        const remake = fp.margin != margin;
        fp.margin = margin;
        try m.putOnLayer(space, fp.id, layer);
        if (remake and fp.border.kind == .dubins) if (m.figureIndex(fp.figure)) |fi| {
            fp.border.path = try m.figureWrap(fi, fp.w, fp.margin, fp.border.radius);
            fp.border.made_w = fp.w;
        };
        m.revision += 1;
    }

    /// The wrap round figure `fi`'s ink placed `w` mm wide, at `margin`,
    /// bending no tighter than `radius`: mm, the ink's bottom left at the
    /// origin.
    pub fn figureWrap(m: *Model, fi: usize, w: f64, margin: f64, radius: f64) Error!geom.Region {
        const al = m.a();
        const shapes = try m.figureShapes(fi, w);
        var pts: std.ArrayList(geom.Point) = .empty;
        for (shapes) |sh| for (sh.outline.wires) |c| {
            try pts.appendSlice(al, try figure_.flatten(al, c.segments, figure_tolerance));
        };
        return geom.wrap.wrap(al, pts.items, margin, radius);
    }

    /// A space's placement's border set: a box, or a wrap no tighter than
    /// `radius` (made now, at its margin).
    pub fn setPlaceBorder(m: *Model, space: usize, index: usize, kind: BorderKind, radius: f64) Error!void {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        const list = m.spaces.items[space].figure_places.items;
        if (index >= list.len) return error.NoSuchItem;
        if (!(radius >= 0)) return error.BadSize;
        const fp = &list[index];
        fp.border.kind = kind;
        fp.border.radius = radius;
        if (kind == .dubins) {
            const fi = m.figureIndex(fp.figure) orelse return error.NoSuchItem;
            fp.border.path = try m.figureWrap(fi, fp.w, fp.margin, radius);
            fp.border.made_w = fp.w;
        }
        m.revision += 1;
    }

    /// A panel's figure placement's border set (its clearance the margin).
    pub fn setArtBorder(m: *Model, panel: usize, index: usize, kind: BorderKind, radius: f64) Error!void {
        if (panel >= m.panels.items.len or index >= m.panels.items[panel].art.items.len) return error.NoSuchItem;
        if (!(radius >= 0)) return error.BadSize;
        const x = &m.panels.items[panel].art.items[index];
        x.border.kind = kind;
        x.border.radius = radius;
        if (kind == .dubins) {
            const fi = m.figureIndex(x.figure) orelse return error.NoSuchItem;
            const w = x.localBox().width();
            x.border.path = try m.figureWrap(fi, w, x.clearance, radius);
            x.border.made_w = w;
        }
        m.revision += 1;
    }

    pub fn removeFigurePlace(m: *Model, space: usize, index: usize) Error!void {
        if (space >= m.spaces.items.len or index >= m.spaces.items[space].figure_places.items.len) return error.NoSuchItem;
        _ = m.spaces.items[space].figure_places.orderedRemove(index);
        m.revision += 1;
    }

    /// The figure with id `id`: its index.
    pub fn figureIndex(m: *const Model, id: ObjectId) ?usize {
        for (m.figures.items, 0..) |f, i| if (f.id == id) return i;
        return null;
    }

    pub fn removeImage(m: *Model, space: usize, index: usize) void {
        _ = m.spaces.items[space].images.orderedRemove(index);
        m.revision += 1;
    }

    /// Starts a new sketch, with a view of it in space `space`, its origin
    /// at `at`. Returns the sketch's index; the view is the space's last.
    /// Kept for older op logs and tests only: a sketch is never made on a
    /// canvas (the owner, 2026-12-02). New sketches are made in their own
    /// space (`addSketchSpace`) and placed by a view (`addSketchView`).
    pub fn addSketch(m: *Model, space: usize, name: []const u8, at: geom.Point) Error!usize {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        const id = m.newId();
        _ = try m.adopt("sketches", .{
            .id = id,
            .sketch = try sketch_.Sketch.init(m.a()),
        });
        try m.nameItem(m.sketches.items[m.sketches.items.len - 1], name);
        const vuid = CoreId.fresh();
        try m.setPlace(vuid, at);
        try m.spaces.items[space].sketch_views.append(m.a(), .{ .id = vuid, .sketch = id });
        m.revision += 1;
        return m.sketches.items.len - 1;
    }

    /// Starts a new sketch in a space of its own (see `Space.home`), its
    /// origin at the space's. Returns the sketch's index; its space is the
    /// last.
    pub fn addSketchSpace(m: *Model, name: []const u8) Error!usize {
        // A part may start with a sketch: no canvas needed (the owner,
        // 2026-11-28), but not a worksheet document.
        if (m.has_sheet) return error.NoRoom;
        const id = m.newId();
        _ = try m.adopt("sketches", .{
            .id = id,
            .sketch = try sketch_.Sketch.init(m.a()),
        });
        try m.nameItem(m.sketches.items[m.sketches.items.len - 1], name);
        _ = try m.homeSpace(m.sketches.items.len - 1);
        return m.sketches.items.len - 1;
    }

    /// Sketch `index`'s own space, made (with its view) if it has none yet.
    pub fn homeSpace(m: *Model, index: usize) Error!usize {
        const sk = try m.sketchAt(index);
        if (m.homeOf(sk.id)) |si| return si;
        const sid = m.spaces.items.len;
        _ = try m.adopt("spaces", .{ .id = m.newId(), .home = sk.id });
        try m.nameItem(m.spaces.items[m.spaces.items.len - 1], m.nameOf(sk));
        try m.addBaseLayer(sid);
        try m.spaces.items[sid].sketch_views.append(m.a(), .{ .id = m.newId(), .sketch = sk.id });
        m.revision += 1;
        return sid;
    }

    /// The own space of the sketch with ID `sketch`, if it has one.
    pub fn homeOf(m: *const Model, sketch: ObjectId) ?usize {
        if (sketch == .none) return null;
        for (m.spaces.items, 0..) |sp, i| if (sp.home == sketch) return i;
        return null;
    }

    /// Whether space `space` is a sketch's own space (not the canvas or a
    /// frame).
    pub fn isHome(m: *const Model, space: usize) bool {
        return space < m.spaces.items.len and m.spaces.items[space].home != .none;
    }

    /// Places another view of sketch `index` in space `space`. Returns the
    /// view's index.
    pub fn addSketchView(m: *Model, space: usize, index: usize, at: geom.Point) Error!usize {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        const sk = try m.sketchAt(index);
        const list = &m.spaces.items[space].sketch_views;
        const vuid = CoreId.fresh();
        try m.setPlace(vuid, at);
        try list.append(m.a(), .{ .id = vuid, .sketch = sk.id });
        m.revision += 1;
        return list.items.len - 1;
    }

    pub fn moveSketchView(m: *Model, space: usize, view: usize, at: geom.Point) Error!void {
        const v = try m.sketchView(space, view);
        if (v.id == .none) _ = try m.giveIds();
        try m.setPlace(v.id, at);
        m.revision += 1;
    }

    pub fn removeSketchView(m: *Model, space: usize, view: usize) Error!void {
        _ = try m.sketchView(space, view);
        _ = m.spaces.items[space].sketch_views.orderedRemove(view);
        m.revision += 1;
    }

    /// Removes sketch `index` with all that is its own: its views, its own
    /// space (`Space.home`, and the views of that space placed elsewhere)
    /// and its drawings (with their placements). Refused while a panel is
    /// made from it or it is projected (`Projection`).
    pub fn removeSketch(m: *Model, index: usize) Error!void {
        const id = (try m.sketchAt(index)).id;
        for (m.panels.items) |pn| if (pn.sketch == id) return error.SketchInUse;
        for (m.spaces.items) |sp| for (sp.projections.items) |p| if (p.sketch == id) return error.SketchInUse;
        // Its drawings, each removed as a figure is (its placements too).
        var f = m.figures.items.len;
        while (f > 0) {
            f -= 1;
            if (m.figures.items[f].sketch == id) try m.removeFigure(f);
        }
        if (m.homeOf(id)) |hi| try m.removeSpace(hi);
        for (m.spaces.items) |sp| {
            var k = sp.sketch_views.items.len;
            while (k > 0) {
                k -= 1;
                if (sp.sketch_views.items[k].sketch == id) _ = sp.sketch_views.orderedRemove(k);
            }
        }
        _ = m.sketches.orderedRemove(index);
        m.revision += 1;
    }

    /// Removes space `index` (never the canvas) with what it holds: its
    /// panels, its content layouts (their flows tidied), and every view of
    /// it placed in another space.
    pub fn removeSpace(m: *Model, index: usize) Error!void {
        if (index == 0 or index >= m.spaces.items.len) return error.NoSuchItem;
        const sid = m.spaces.items[index].id;
        var p = m.panels.items.len;
        while (p > 0) {
            p -= 1;
            if (m.panels.items[p].space == sid) m.removePanel(p);
        }
        for (m.spaces.items[index].regions.items) |r| m.forget(r.id);
        _ = m.spaces.orderedRemove(index);
        for (m.spaces.items) |sp| {
            var k = sp.views.items.len;
            while (k > 0) {
                k -= 1;
                if (sp.views.items[k].source == sid) _ = sp.views.orderedRemove(k);
            }
        }
        m.tidyFlows();
        m.revision += 1;
    }

    /// Adds a figure made of `paths` (copied), its name `name`, from file
    /// `source` (a name, or ""). Returns its index.
    /// Keeps image file `data` (`px_w` × `px_h` pixels, mean colour
    /// `tint`) in the document as `name` (made unique among its images);
    /// its index.
    pub fn addImageFile(m: *Model, name: []const u8, data: []const u8, format: ImageFormat, px_w: u32, px_h: u32, tint: art_.Color, source: []const u8) Error!usize {
        if (px_w == 0 or px_h == 0 or data.len == 0) return error.BadSize;
        const al = m.a();
        var buf: [96]u8 = undefined;
        var n = name;
        var k: usize = 2;
        while (m.imageFileByName(n) != null) : (k += 1) n = std.fmt.bufPrint(&buf, "{s}{d}", .{ name, k }) catch return error.BadValue;
        try m.image_files.append(al, .{ .id = m.newId(), .name = try al.dupe(u8, n), .px_w = px_w, .px_h = px_h, .data = try al.dupe(u8, data), .format = format, .source = try al.dupe(u8, source), .tint = tint });
        m.revision += 1;
        return m.image_files.items.len - 1;
    }

    /// Keeps an image file linked, not embedded: its file `path` (relative
    /// to the part's folder) and SHA-256 `sha256` (hex), its bytes those
    /// this run keeps by that hash (`linked.put` first), else none until
    /// the file is read. `name` made unique among its images; its index.
    pub fn addLinkedImageFile(m: *Model, name: []const u8, path: []const u8, sha256: []const u8, format: ImageFormat, px_w: u32, px_h: u32, tint: art_.Color, source: []const u8) Error!usize {
        if (px_w == 0 or px_h == 0 or path.len == 0 or sha256.len != 64) return error.BadSize;
        const al = m.a();
        var buf: [96]u8 = undefined;
        var n = name;
        var k: usize = 2;
        while (m.imageFileByName(n) != null) : (k += 1) n = std.fmt.bufPrint(&buf, "{s}{d}", .{ name, k }) catch return error.BadValue;
        try m.image_files.append(al, .{ .id = m.newId(), .name = try al.dupe(u8, n), .px_w = px_w, .px_h = px_h, .data = linked_.get(sha256) orelse &.{}, .format = format, .source = try al.dupe(u8, source), .tint = tint, .path = try al.dupe(u8, path), .sha256 = try al.dupe(u8, sha256) });
        m.revision += 1;
        return m.image_files.items.len - 1;
    }

    /// Links image file `id` to file `path` with SHA-256 `sha256` (hex),
    /// or embeds it again (`path` empty: its bytes as they are now). Its
    /// bytes become those kept by that hash, when this run has them.
    pub fn linkImageFile(m: *Model, id: ObjectId, path: []const u8, sha256: []const u8) Error!void {
        const i = m.imageFileIndex(id) orelse return error.NoSuchItem;
        const f = &m.image_files.items[i];
        if (path.len == 0) {
            if (f.data.len == 0) return error.BadValue;
            f.path = "";
            f.sha256 = "";
        } else {
            if (sha256.len != 64) return error.BadValue;
            f.path = try m.a().dupe(u8, path);
            f.sha256 = try m.a().dupe(u8, sha256);
            f.data = linked_.get(sha256) orelse &.{};
        }
        m.revision += 1;
    }

    /// Places an image linked, not embedded (see `addLinkedImageFile`), in
    /// space `space` as `addImage` does; its index.
    pub fn addLinkedImage(m: *Model, space: usize, name: []const u8, path: []const u8, sha256: []const u8, format: ImageFormat, px_w: u32, px_h: u32, box: geom.Box, layer: ObjectId) Error!usize {
        if (path.len == 0 or sha256.len != 64) return error.BadValue;
        const k = try m.addImage(space, name, "", format, px_w, px_h, box, layer);
        const im = &m.spaces.items[space].images.items[k];
        im.path = try m.a().dupe(u8, path);
        im.sha256 = try m.a().dupe(u8, sha256);
        im.data = linked_.get(sha256) orelse &.{};
        return k;
    }

    /// Links placed image `id` in space `space` to file `path` with SHA-256
    /// `sha256`, or embeds it again (`path` empty), as `linkImageFile`.
    pub fn linkImage(m: *Model, space: usize, id: ObjectId, path: []const u8, sha256: []const u8) Error!void {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        for (m.spaces.items[space].images.items) |*im| {
            if (im.id != id) continue;
            if (path.len == 0) {
                if (im.data.len == 0) return error.BadValue;
                im.path = "";
                im.sha256 = "";
            } else {
                if (sha256.len != 64) return error.BadValue;
                im.path = try m.a().dupe(u8, path);
                im.sha256 = try m.a().dupe(u8, sha256);
                im.data = linked_.get(sha256) orelse &.{};
            }
            m.revision += 1;
            return;
        }
        return error.NoSuchItem;
    }

    /// Adds 3D reference file `path` as `name` (made unique among them);
    /// its index.
    pub fn addReference3d(m: *Model, name: []const u8, path: []const u8, up: Up3d) Error!usize {
        if (path.len == 0) return error.BadValue;
        const al = m.a();
        var buf: [128]u8 = undefined;
        var n = name;
        var k: usize = 2;
        while (m.reference3dByName(n) != null) : (k += 1) n = std.fmt.bufPrint(&buf, "{s}{d}", .{ name, k }) catch return error.BadValue;
        try m.references3d.append(al, .{ .id = m.newId(), .name = try al.dupe(u8, n), .path = try al.dupe(u8, path), .up = up });
        m.revision += 1;
        return m.references3d.items.len - 1;
    }

    /// Places a generated object in space `space`: what operation
    /// `operation` of extension `extension` makes from `args` (JSON), its
    /// origin at `at`; its ID. Its name is `name`, numbered when taken.
    pub fn addGenerated(m: *Model, space: usize, name: []const u8, extension: []const u8, operation: []const u8, args: []const u8, at: geom.Point) Error!ObjectId {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        if (extension.len == 0 or operation.len == 0) return error.BadValue;
        const al = m.a();
        var buf: [128]u8 = undefined;
        var n = name;
        var k: usize = 2;
        while (m.generatedByName(n) != null) : (k += 1) n = std.fmt.bufPrint(&buf, "{s}{d}", .{ name, k }) catch return error.BadValue;
        const id = m.newId();
        try m.spaces.items[space].generated.append(al, .{ .id = id, .extension = try al.dupe(u8, extension), .operation = try al.dupe(u8, operation), .args = try al.dupe(u8, args), .at = at });
        try m.nameItem(&m.spaces.items[space].generated.items[m.spaces.items[space].generated.items.len - 1], n);
        m.revision += 1;
        return id;
    }

    /// Generated object `id`'s arguments set to `args` (JSON): it is made
    /// again from them.
    pub fn setGeneratedArgs(m: *Model, id: ObjectId, args: []const u8) Error!void {
        const g = m.generatedPtr(id) orelse return error.NoSuchObject;
        g.args = try m.a().dupe(u8, args);
        m.revision += 1;
    }

    /// Generated object `id` moved: its origin at `at`.
    pub fn moveGenerated(m: *Model, id: ObjectId, at: geom.Point) Error!void {
        const g = m.generatedPtr(id) orelse return error.NoSuchObject;
        g.at = at;
        m.revision += 1;
    }

    /// Sketch `p.sketch` projected into space `space`'s objects as `p`
    /// says (`Projection`), after its others; its ID. Its name is `p.name`
    /// (or "Projection"), numbered when taken.
    pub fn addProjection(m: *Model, space: usize, p: Projection) Error!ObjectId {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        if (m.sketchIndex(p.sketch) == null) return error.NoSuchObject;
        try checkProjection(p);
        const al = m.a();
        var buf: [128]u8 = undefined;
        const base = if (m.nameOf(p).len > 0) m.nameOf(p) else "Projection";
        var n = base;
        var k: usize = 2;
        while (m.projectionByName(n) != null) : (k += 1) n = std.fmt.bufPrint(&buf, "{s}{d}", .{ base, k }) catch return error.BadValue;
        var q = p;
        q.id = m.newId();
        try m.nameItem(&q, n);
        q.targets = try al.dupe(ObjectId, p.targets);
        if (p.keep) |kc| q.keep = .{ .name = try al.dupe(u8, kc.name), .color = kc.color };
        try m.spaces.items[space].projections.append(al, q);
        m.revision += 1;
        return q.id;
    }

    /// Projection `id` set to `p` (its ID and name kept).
    pub fn setProjection(m: *Model, id: ObjectId, p: Projection) Error!void {
        const at = m.projectionPtr(id) orelse return error.NoSuchObject;
        if (m.sketchIndex(p.sketch) == null) return error.NoSuchObject;
        try checkProjection(p);
        const al = m.a();
        var q = p;
        q.id = at.id;
        try m.nameItem(&q, m.nameOf(at));
        q.targets = try al.dupe(ObjectId, p.targets);
        if (p.keep) |kc| q.keep = .{ .name = try al.dupe(u8, kc.name), .color = kc.color };
        at.* = q;
        m.revision += 1;
    }

    /// Reference plane `p` added to space `space`; its ID. Its name is
    /// `p.name` (or "Plane"), numbered when taken.
    pub fn addRefPlane(m: *Model, space: usize, p: RefPlane) Error!ObjectId {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        try checkRefPlane(p);
        const al = m.a();
        var buf: [128]u8 = undefined;
        const base = if (p.name.len > 0) p.name else "Plane";
        var n = base;
        var k: usize = 1;
        if (p.name.len == 0) n = std.fmt.bufPrint(&buf, "{s}{d}", .{ base, k }) catch return error.BadValue;
        while (m.refPlaneByName(n) != null) {
            k += 1;
            n = std.fmt.bufPrint(&buf, "{s}{d}", .{ base, k }) catch return error.BadValue;
        }
        var q = p;
        q.id = m.newId();
        q.name = try al.dupe(u8, n);
        try m.spaces.items[space].ref_planes.append(al, q);
        m.revision += 1;
        return q.id;
    }

    /// Reference plane `id` set to `p` (its ID kept; its name too unless
    /// `p` names it).
    /// Adds reference plane `p` to 3D reference `ref` (in its frame, see
    /// `Reference3d.planes`); its ID.
    pub fn addReferencePlane(m: *Model, ref: ObjectId, p: RefPlane) Error!ObjectId {
        const ri = m.reference3dIndex(ref) orelse return error.NoSuchObject;
        try checkRefPlane(p);
        const al = m.a();
        var buf: [128]u8 = undefined;
        const r = &m.references3d.items[ri];
        var n: []const u8 = p.name;
        var k: usize = 1;
        if (p.name.len == 0) n = std.fmt.bufPrint(&buf, "Plane{d}", .{k}) catch return error.BadValue;
        while (planeNamed(r.planes, n)) {
            k += 1;
            n = std.fmt.bufPrint(&buf, "{s}{d}", .{ if (p.name.len > 0) p.name else "Plane", k }) catch return error.BadValue;
        }
        var q = p;
        q.id = m.newId();
        q.name = try al.dupe(u8, n);
        const list = try al.alloc(RefPlane, r.planes.len + 1);
        @memcpy(list[0..r.planes.len], r.planes);
        list[r.planes.len] = q;
        r.planes = list;
        m.revision += 1;
        return q.id;
    }

    fn planeNamed(planes: []const RefPlane, name: []const u8) bool {
        for (planes) |p| if (std.mem.eql(u8, p.name, name)) return true;
        return false;
    }

    /// The 3D reference carrying reference plane `id`, if one does (else
    /// it is a space's).
    pub fn refPlaneOwner(m: *const Model, id: ObjectId) ?ObjectId {
        for (m.references3d.items) |r| for (r.planes) |p| if (p.id == id) return r.id;
        return null;
    }

    pub fn setRefPlane(m: *Model, id: ObjectId, p: RefPlane) Error!void {
        const at = m.refPlanePtr(id) orelse return error.NoSuchObject;
        try checkRefPlane(p);
        var q = p;
        q.id = at.id;
        q.name = if (p.name.len > 0 and !std.mem.eql(u8, p.name, at.name)) try m.a().dupe(u8, p.name) else at.name;
        at.* = q;
        m.revision += 1;
    }

    pub fn removeRefPlane(m: *Model, id: ObjectId) Error!void {
        for (m.spaces.items) |sp| for (sp.ref_planes.items, 0..) |p, i| if (p.id == id) {
            _ = sp.ref_planes.orderedRemove(i);
            m.revision += 1;
            return;
        };
        for (m.references3d.items) |*r| for (r.planes, 0..) |p, i| if (p.id == id) {
            const list = try m.a().alloc(RefPlane, r.planes.len - 1);
            @memcpy(list[0..i], r.planes[0..i]);
            @memcpy(list[i..], r.planes[i + 1 ..]);
            r.planes = list;
            // Tracks set on it go back to the flat face.
            for (m.prototypes.items) |*pr| for (pr.solids) |so| for (so.slots) |sl| if (sl.plane == id) {
                const solids = try m.a().dupe(TileSolid, pr.solids);
                for (solids) |*s2| {
                    var keep: std.ArrayList(PlaneSlot) = .empty;
                    for (s2.slots) |x| if (x.plane != id) try keep.append(m.a(), x);
                    s2.slots = keep.items;
                }
                pr.solids = solids;
                break;
            };
            m.revision += 1;
            return;
        };
        return error.NoSuchObject;
    }

    pub fn refPlanePtr(m: *Model, id: ObjectId) ?*RefPlane {
        for (m.spaces.items) |sp| for (sp.ref_planes.items) |*p| if (p.id == id) return p;
        // A reference's planes are the model's own copies (made in
        // `addReferencePlane`, `setReference3d`).
        for (m.references3d.items) |r| for (r.planes) |*p| if (p.id == id) return @constCast(p);
        return null;
    }

    pub fn refPlaneByName(m: *const Model, name: []const u8) ?ObjectId {
        for (m.spaces.items) |sp| for (sp.ref_planes.items) |p| if (std.mem.eql(u8, p.name, name)) return p.id;
        return null;
    }

    fn checkRefPlane(p: RefPlane) Error!void {
        const dot = p.x[0] * p.y[0] + p.x[1] * p.y[1] + p.x[2] * p.y[2];
        const lx = @sqrt(p.x[0] * p.x[0] + p.x[1] * p.x[1] + p.x[2] * p.x[2]);
        const ly = @sqrt(p.y[0] * p.y[0] + p.y[1] * p.y[1] + p.y[2] * p.y[2]);
        if (@abs(lx - 1) > 1e-6 or @abs(ly - 1) > 1e-6 or @abs(dot) > 1e-6) return error.BadValue;
        for (p.origin) |v| if (!std.math.isFinite(v)) return error.BadValue;
        if (!(p.size > 0)) return error.BadValue;
    }

    pub fn removeProjection(m: *Model, id: ObjectId) Error!void {
        for (m.spaces.items) |sp| for (sp.projections.items, 0..) |p, i| if (p.id == id) {
            _ = sp.projections.orderedRemove(i);
            m.revision += 1;
            return;
        };
        return error.NoSuchObject;
    }

    pub fn projectionPtr(m: *Model, id: ObjectId) ?*Projection {
        for (m.spaces.items) |sp| for (sp.projections.items) |*p| if (p.id == id) return p;
        return null;
    }

    pub fn projectionByName(m: *const Model, name: []const u8) ?ObjectId {
        for (m.spaces.items) |sp| for (sp.projections.items) |p| if (std.mem.eql(u8, m.nameOf(p), name)) return p.id;
        return null;
    }

    fn checkProjection(p: Projection) Error!void {
        const dot = p.x[0] * p.normal[0] + p.x[1] * p.normal[1] + p.x[2] * p.normal[2];
        const lx = @sqrt(p.x[0] * p.x[0] + p.x[1] * p.x[1] + p.x[2] * p.x[2]);
        const ln = @sqrt(p.normal[0] * p.normal[0] + p.normal[1] * p.normal[1] + p.normal[2] * p.normal[2]);
        if (!(@abs(lx - 1) < 1e-6 and @abs(ln - 1) < 1e-6 and @abs(dot) < 1e-6)) return error.BadValue;
        if (p.depth) |d| if (!(d > 0 and std.math.isFinite(d))) return error.BadValue;
        if (p.mode == .follow and p.depth == null) return error.BadValue;
        for (p.origin) |v| if (!std.math.isFinite(v)) return error.BadValue;
    }

    /// Places 3D reference `reference` in space `space`, its footprint's
    /// centre at `at`, turned `turn` degrees; `foot`: its footprint's size
    /// as read (for its extent). Its name is the reference's, numbered
    /// when taken; its ID.
    pub fn addPlacedModel(m: *Model, space: usize, reference: ObjectId, at: geom.Point, turn: f64, foot: [2]f64) Error!ObjectId {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        const ri = m.reference3dIndex(reference) orelse return error.NoSuchObject;
        if (!std.math.isFinite(at.x) or !std.math.isFinite(at.y) or !std.math.isFinite(turn)) return error.BadValue;
        const al = m.a();
        const name = m.references3d.items[ri].name;
        var buf: [128]u8 = undefined;
        var n = name;
        var k: usize = 2;
        while (m.placedModelByName(n) != null) : (k += 1) n = std.fmt.bufPrint(&buf, "{s}{d}", .{ name, k }) catch return error.BadValue;
        const id = m.newId();
        const uid = id;
        try m.setPlace(uid, at);
        try m.spaces.items[space].models.append(al, .{ .id = id, .reference = reference, .turn = turn, .foot = foot });
        try m.nameItem(&m.spaces.items[space].models.items[m.spaces.items[space].models.items.len - 1], n);
        m.revision += 1;
        return id;
    }

    /// Puts placed model `id` on layer `layer` of its space.
    pub fn setPlacedModelLayer(m: *Model, id: ObjectId, layer: ObjectId) Error!void {
        for (m.spaces.items, 0..) |sp, si| for (sp.models.items) |x| if (x.id == id) {
            if (sp.layerIndex(layer) == null) return error.NoSuchLayer;
            try m.putOnLayer(si, x.id, layer);
            m.revision += 1;
            return;
        };
        return error.NoSuchObject;
    }

    /// Placed model `id` changed: where it stands, its turn, its name,
    /// its footprint (its reference stays; its layer: `setPlacedModelLayer`).
    pub fn setPlacedModel(m: *Model, id: ObjectId, p: PlacedModel, at: geom.Point, name: []const u8) Error!void {
        const cur = m.placedModelPtr(id) orelse return error.NoSuchObject;
        if (name.len == 0 or !std.math.isFinite(at.x) or !std.math.isFinite(at.y) or !std.math.isFinite(p.turn)) return error.BadValue;
        if (m.placedModelByName(name)) |o| if (o != id) return error.BadValue;
        var c = cur.*;
        try m.nameItem(&c, name);
        c.turn = p.turn;
        c.foot = p.foot;
        cur.* = c;
        if (cur.id == .none) _ = try m.giveIds();
        try m.setPlace(m.placedModelPtr(id).?.id, at);
        m.revision += 1;
    }

    pub fn removePlacedModel(m: *Model, id: ObjectId) Error!void {
        for (m.spaces.items) |sp| for (sp.models.items, 0..) |g, i| if (g.id == id) {
            _ = sp.models.orderedRemove(i);
            m.revision += 1;
            return;
        };
        return error.NoSuchObject;
    }

    pub fn placedModelPtr(m: *Model, id: ObjectId) ?*PlacedModel {
        for (m.spaces.items) |sp| for (sp.models.items) |*g| if (g.id == id) return g;
        return null;
    }

    pub fn placedModelByName(m: *const Model, name: []const u8) ?ObjectId {
        for (m.spaces.items) |sp| for (sp.models.items) |g| if (std.mem.eql(u8, m.nameOf(g), name)) return g.id;
        return null;
    }

    pub fn removeGenerated(m: *Model, id: ObjectId) Error!void {
        for (m.spaces.items) |sp| for (sp.generated.items, 0..) |g, i| if (g.id == id) {
            _ = sp.generated.orderedRemove(i);
            m.revision += 1;
            return;
        };
        return error.NoSuchObject;
    }

    pub fn generatedPtr(m: *Model, id: ObjectId) ?*Generated {
        for (m.spaces.items) |sp| for (sp.generated.items) |*g| if (g.id == id) return g;
        return null;
    }

    pub fn generatedByName(m: *const Model, name: []const u8) ?ObjectId {
        for (m.spaces.items) |sp| for (sp.generated.items) |g| if (std.mem.eql(u8, m.nameOf(g), name)) return g.id;
        return null;
    }

    /// Changes 3D reference `id` (its name, file, up axis or colour).
    pub fn setReference3d(m: *Model, id: ObjectId, r: Reference3d) Error!void {
        const i = m.reference3dIndex(id) orelse return error.NoSuchObject;
        if (r.path.len == 0 or r.name.len == 0) return error.BadValue;
        if (m.reference3dByName(r.name)) |j| if (j != i) return error.BadValue;
        var c = r;
        c.id = id;
        c.name = try m.a().dupe(u8, r.name);
        c.path = try m.a().dupe(u8, r.path);
        c.data = try m.a().dupe(u8, r.data);
        c.sha256 = try m.a().dupe(u8, r.sha256);
        c.planes = try m.a().dupe(RefPlane, r.planes);
        m.references3d.items[i] = c;
        m.revision += 1;
    }

    /// Removes 3D reference `id`; refused while a prototype's tiles carry it.
    pub fn removeReference3d(m: *Model, id: ObjectId) Error!void {
        const i = m.reference3dIndex(id) orelse return error.NoSuchObject;
        for (m.prototypes.items) |p| for (p.solids) |so| if (so.reference == id) return error.ReferenceInUse;
        for (m.spaces.items) |sp| for (sp.models.items) |pm| if (pm.reference == id) return error.ReferenceInUse;
        _ = m.references3d.orderedRemove(i);
        m.revision += 1;
    }

    pub fn reference3dIndex(m: *const Model, id: ObjectId) ?usize {
        for (m.references3d.items, 0..) |r, i| if (r.id == id) return i;
        return null;
    }

    pub fn reference3dByName(m: *const Model, name: []const u8) ?usize {
        for (m.references3d.items, 0..) |r, i| if (std.mem.eql(u8, r.name, name)) return i;
        return null;
    }

    pub fn imageFileIndex(m: *const Model, id: ObjectId) ?usize {
        for (m.image_files.items, 0..) |f, i| if (f.id == id) return i;
        return null;
    }

    pub fn imageFileByName(m: *const Model, name: []const u8) ?usize {
        for (m.image_files.items, 0..) |f, i| if (std.mem.eql(u8, f.name, name)) return i;
        return null;
    }

    pub fn addFigure(m: *Model, name: []const u8, paths: []const figure_.Path, source: []const u8) Error!usize {
        const al = m.a();
        const copy = try al.alloc(figure_.Path, paths.len);
        for (paths, copy) |p, *c| {
            c.* = p;
            const subs = try al.alloc(figure_.Subpath, p.subpaths.len);
            for (p.subpaths, subs) |sp, *o| o.* = .{ .segments = try al.dupe(geom.Segment, sp.segments), .closed = sp.closed };
            c.subpaths = subs;
        }
        try m.figures.append(al, .{
            .id = m.newId(),
            .paths = copy,
            .source = try al.dupe(u8, source),
        });
        try m.nameItem(&m.figures.items[m.figures.items.len - 1], name);
        m.revision += 1;
        return m.figures.items.len - 1;
    }

    /// Renames a figure, and its placements with it.
    pub fn renameFigure(m: *Model, index: usize, name: []const u8) Error!void {
        if (index >= m.figures.items.len) return error.NoSuchItem;
        const id = m.figures.items[index].id;
        const n = try m.a().dupe(u8, name);
        try m.nameItem(&m.figures.items[index], n);
        m.figures.items[index].default_name = false;
        for (m.spaces.items) |sp| for (sp.figure_places.items) |*fp| {
            if (fp.figure == id) try m.nameItem(&fp, n);
        };
        for (m.panels.items) |*p| for (p.art.items) |*x| {
            if (x.figure == id) x.name = n;
        };
        m.revision += 1;
    }

    /// Removes a figure and every placement of it.
    pub fn removeFigure(m: *Model, index: usize) Error!void {
        if (index >= m.figures.items.len) return error.NoSuchItem;
        const id = m.figures.items[index].id;
        for (m.spaces.items) |sp| {
            var k: usize = sp.figure_places.items.len;
            while (k > 0) {
                k -= 1;
                if (sp.figure_places.items[k].figure == id) _ = sp.figure_places.orderedRemove(k);
            }
        }
        for (m.panels.items) |*p| {
            var k: usize = p.art.items.len;
            while (k > 0) {
                k -= 1;
                if (p.art.items[k].figure == id) _ = p.art.orderedRemove(k);
            }
        }
        _ = m.figures.orderedRemove(index);
        m.revision += 1;
    }

    /// How many times figure `index` is placed (in spaces and on panels).
    pub fn figureUses(m: *const Model, index: usize) usize {
        if (index >= m.figures.items.len) return 0;
        const id = m.figures.items[index].id;
        var n: usize = 0;
        for (m.spaces.items) |sp| for (sp.figure_places.items) |fp| {
            if (fp.figure == id) n += 1;
        };
        for (m.panels.items) |p| for (p.art.items) |x| {
            if (x.figure == id) n += 1;
        };
        return n;
    }

    /// Figure `index`'s ink, `w` mm wide (its proportions kept), its
    /// bottom left at the origin; empty when it has no ink.
    pub fn figureShapes(m: *Model, index: usize, w: f64) Error![]const art_.Shape {
        const al = m.a();
        const ink = try figure_.ink(al, m.figures.items[index], figure_tolerance);
        const b = figure_.inkBounds(ink);
        if (b.isEmpty() or !(b.width() > 0) or !(w > 0)) return &.{};
        const k = w / b.width();
        const t = geom.Affine.translate(-b.x0, -b.y0).then(geom.Affine.scale(k));
        return art_.transformShapes(al, ink, t);
    }

    /// A transformed figure placement's ink, in the panel frame: the
    /// figure's geometry transformed first (fitted to the placement's
    /// width as made, then its transform about its origin), its ink made
    /// after, so strokes keep their weight (the owner, 2026-11-29). Null
    /// when `x` is not a transformed figure placement.
    pub fn figureInkMapped(m: *const Model, al: std.mem.Allocator, x: PanelArt) std.mem.Allocator.Error!?[]const art_.Shape {
        if (x.figure == .none or x.xf.isIdentity()) return null;
        const fi = m.figureIndex(x.figure) orelse return null;
        const f = m.figures.items[fi];
        const plain = try figure_.ink(al, f, figure_tolerance);
        const b = figure_.inkBounds(plain);
        const lb = x.localBox();
        if (b.isEmpty() or !(b.width() > 0) or lb.isEmpty()) return null;
        const k = lb.width() / b.width();
        // Native to its own frame (as figureShapes makes it), and back.
        const n = geom.Affine.translate(-b.x0, -b.y0).then(geom.Affine.scale(k));
        const n_inv = n.inverse() orelse return null;
        const pre = n.then(x.xf.about(x.holds.on(lb))).then(n_inv);
        const ink = try figure_.ink(al, try figure_.mapped(al, f, pre), figure_tolerance);
        return try art_.transformShapes(al, ink, n.then(geom.Affine.translate(x.at.x, x.at.y)));
    }

    /// Places figure `figure` on panel `panel` as line art: its ink's
    /// bottom left at `at` (panel frame), `w` mm wide; what flows under it
    /// flows round its box at the placement margin. Its index among the
    /// panel's art.
    pub fn placeFigureOnPanel(m: *Model, panel: usize, figure: usize, at: geom.Point, w: f64) Error!usize {
        if (panel >= m.panels.items.len or figure >= m.figures.items.len) return error.NoSuchItem;
        if (!(w > 0)) return error.BadSize;
        const shapes = try m.figureShapes(figure, w);
        if (shapes.len == 0) return error.BadSize;
        const f = m.figures.items[figure];
        const list = &m.panels.items[panel].art;
        try list.append(m.a(), .{
            .id = m.newId(),
            .name = try m.a().dupe(u8, m.nameOf(f)),
            .at = at,
            .shapes = shapes,
            .wrap = .bounds,
            .clearance = default_figure_margin,
            .figure = f.id,
        });
        m.revision += 1;
        return list.items.len - 1;
    }

    /// Line art that is a figure's placement, made `w` mm wide (its
    /// proportions kept), its bottom left where it was.
    pub fn setFigureArtWidth(m: *Model, panel: usize, index: usize, w: f64) Error!void {
        if (panel >= m.panels.items.len or index >= m.panels.items[panel].art.items.len) return error.NoSuchItem;
        const x = &m.panels.items[panel].art.items[index];
        const fi = m.figureIndex(x.figure) orelse return error.NoSuchItem;
        if (!(w > 0)) return error.BadSize;
        x.shapes = try m.figureShapes(fi, w);
        m.revision += 1;
    }

    /// Figure `index`'s drawing replaced (from a file read again): every
    /// placement follows, keeping its width and corner.
    pub fn replaceFigure(m: *Model, index: usize, paths: []const figure_.Path, source: []const u8) Error!void {
        if (index >= m.figures.items.len) return error.NoSuchItem;
        const al = m.a();
        const copy = try al.alloc(figure_.Path, paths.len);
        for (paths, copy) |p, *c| {
            c.* = p;
            const subs = try al.alloc(figure_.Subpath, p.subpaths.len);
            for (p.subpaths, subs) |sp, *o| o.* = .{ .segments = try al.dupe(geom.Segment, sp.segments), .closed = sp.closed };
            c.subpaths = subs;
        }
        const f = &m.figures.items[index];
        f.paths = copy;
        f.source = try al.dupe(u8, source);
        const fb = f.bounds();
        for (m.spaces.items) |sp| for (sp.figure_places.items) |*fp| {
            if (fp.figure != f.id) continue;
            if (fb.width() > 0) fp.h = fp.w * fb.height() / fb.width();
            if (fp.border.kind == .dubins) {
                fp.border.path = try m.figureWrap(index, fp.w, fp.margin, fp.border.radius);
                fp.border.made_w = fp.w;
            }
        };
        for (m.panels.items) |*p| for (p.art.items) |*x| {
            if (x.figure != f.id or x.sketch_ink) continue;
            const w = x.localBox().width();
            x.shapes = try m.figureShapes(index, if (w > 0) w else 10);
            if (x.border.kind == .dubins) {
                x.border.path = try m.figureWrap(index, x.localBox().width(), x.clearance, x.border.radius);
                x.border.made_w = x.localBox().width();
            }
        };
        m.revision += 1;
    }

    pub fn renameSketch(m: *Model, index: usize, name: []const u8) Error!void {
        const sk = try m.sketchAt(index);
        try m.nameItem(sk, try m.a().dupe(u8, name));
        sk.default_name = false;
        m.revision += 1;
    }

    /// Puts sketch `index` on a face of a panel (or on none).
    pub fn setSketchSupport(m: *Model, index: usize, support: SketchSupport) Error!void {
        const sk = try m.sketchAt(index);
        if (support.panel != .none and m.panelIndex(support.panel) == null) return error.NoSuchObject;
        sk.support = support;
        m.revision += 1;
    }

    pub fn sketchAt(m: *Model, index: usize) Error!*SketchItem {
        if (index >= m.sketches.items.len) return error.NoSuchItem;
        return m.sketches.items[index];
    }

    /// The index of the sketch with ID `id`.
    pub fn sketchIndex(m: *const Model, id: ObjectId) ?usize {
        for (m.sketches.items, 0..) |sk, i| if (sk.id == id) return i;
        return null;
    }

    pub fn sketchView(m: *Model, space: usize, view: usize) Error!*SketchInset {
        if (space >= m.spaces.items.len or view >= m.spaces.items[space].sketch_views.items.len) return error.NoSuchItem;
        return &m.spaces.items[space].sketch_views.items[view];
    }

    /// Makes a panel of the view `view` of an enclosed sketch, in space
    /// `space`: the view becomes the panel, its edge the sketch's outlines
    /// (cut by nesting), and it follows the sketch. What the outermost
    /// outline encloses (content layouts) moves onto the panel, keeping
    /// where it is. Refused unless the sketch's output has exactly one
    /// outermost closed outline. Returns the panel's index.
    /// Inserts sketch `index` into space `space` as a panel, its origin at
    /// `at` (a view placed and made a panel at once; see
    /// `makeSketchPanel`). Refused, changing nothing, unless the sketch is
    /// enclosed. Returns the panel's index.
    pub fn insertSketchPanel(m: *Model, space: usize, index: usize, at: geom.Point) Error!usize {
        const it = try m.sketchAt(index);
        _ = (try m.sketchEdge(it.used(), true, true)) orelse return error.NotEnclosed;
        // The ID its edge took here when it was made twice (op logs replay
        // with the IDs they had).
        _ = m.newId();
        const vi = try m.addSketchView(space, index, at);
        return m.makeSketchPanel(space, vi);
    }

    pub fn makeSketchPanel(m: *Model, space: usize, view: usize) Error!usize {
        const v = (try m.sketchView(space, view)).*;
        const si = m.sketchIndex(v.sketch) orelse return error.NoSuchItem;
        var name_buf: [64]u8 = undefined;
        const name = m.nextPanelName(&name_buf, m.spaces.items[space].id, "Panel");
        var p: Panel = .{
            .id = m.newId(),
            .default_name = true,
            .space = m.spaces.items[space].id,
            .w = 1,
            .h = 1,
            .sketch = v.sketch,
            .sketch_at = m.posOf(v),
            // The drawing being worked on now, kept when another is chosen.
            .drawing = if (m.sketchFigure(v.sketch)) |fi| m.figures.items[fi].id else .none,
        };
        const edge = (try m.sketchEdge(m.sketches.items[si].used(), true, m.sketchFigure(v.sketch) != null)) orelse return error.NotEnclosed;
        var edge_art = edge.art;
        edge_art.id = m.newId();
        try m.setName(p.id, name);
        try m.setPlace(p.id, .{ .x = m.posOf(v).x + edge.min.x, .y = m.posOf(v).y + edge.min.y });
        p.w = edge.w;
        p.h = edge.h;
        p.edge = edge_art;
        // What the outermost outline encloses moves onto the panel.
        const outer: geom.Region = .{ .wires = edge.art.shapes[0].outline.wires[0..1] };
        const off: geom.Point = m.posOf(p);
        const inside = struct {
            fn f(o: geom.Region, d: geom.Point, q: geom.Point) bool {
                return art_.contains(o, .{ .x = q.x - d.x, .y = q.y - d.y });
            }
            fn box(o: geom.Region, d: geom.Point, bx: geom.Box) bool {
                if (bx.isEmpty()) return false;
                return f(o, d, .{ .x = bx.x0, .y = bx.y0 }) and f(o, d, .{ .x = bx.x1, .y = bx.y0 }) and
                    f(o, d, .{ .x = bx.x0, .y = bx.y1 }) and f(o, d, .{ .x = bx.x1, .y = bx.y1 });
            }
        };
        const src = m.spaces.items[space];
        const d: geom.Point = .{ .x = -off.x, .y = -off.y };
        var i = src.regions.items.len;
        while (i > 0) {
            i -= 1;
            const rg = src.regions.items[i];
            if (!inside.box(outer, off, rg.bounds(m.posOf(rg)))) continue;
            const moved = src.regions.orderedRemove(i);
            const mo = m.posOf(moved);
            try m.setPlace(moved.id, .{ .x = mo.x + d.x, .y = mo.y + d.y });
            try p.regions.insert(m.a(), 0, moved);
        }
        for (p.regions.items) |x| m.forget(x.id);
        // Its grid fills (their stamps and instances) move with it.
        {
            var gi = src.grids.items.len;
            while (gi > 0) {
                gi -= 1;
                if (!src.grids.items[gi].fill or src.grids.items[gi].sketch != v.sketch) continue;
                try p.grids.insert(m.a(), 0, src.grids.orderedRemove(gi));
            }
        }
        const on = m.layerOf(space, v.id);
        _ = m.spaces.items[space].sketch_views.orderedRemove(view);
        try m.panels.append(m.a(), p);
        try m.admit(space, &m.panels.items[m.panels.items.len - 1].id, on);
        try m.syncSketchPanelInk(m.panels.items.len - 1);
        m.revision += 1;
        return m.panels.items.len - 1;
    }

    /// Whether a sketch panel cuts islands (see `Panel.islands`).
    // Grids.

    /// The shape grid `gi` of panel `panel` has: its own, or the one it
    /// follows (through any chain of links).
    pub fn gridShape(m: *const Model, parent: Parent, gi: usize) GridShape {
        return m.gridShapeFrom(parent, gi, 0);
    }

    /// Grid `gi`'s shape, `hops` links from the grid asked about: an
    /// array's from its sketch, wherever in the chain it is.
    fn gridShapeFrom(m: *const Model, parent: Parent, gi: usize, hops: usize) GridShape {
        if (m.fillFrame(parent, gi)) |ff| {
            var sh = m.gridsIn(parent)[gi].shape;
            const side = ff.side();
            sh.pitch_x = side;
            sh.pitch_y = side;
            sh.stretch_x = 1;
            sh.stretch_y = 1;
            sh.polar = null;
            sh.fill = true;
            return sh;
        }
        if (m.arrayLayout(parent, gi)) |al| return al.shape;
        const g = m.gridsIn(parent)[gi];
        if (g.link != .none and hops < 16) {
            if (m.findGrid(g.link)) |at| return m.gridShapeFrom(at.parent, at.index, hops + 1);
        }
        return g.shape;
    }

    /// The panel and index of grid `id`.
    pub fn findGrid(m: *const Model, id: ObjectId) ?struct { parent: Parent, index: usize } {
        if (id == .none) return null;
        for (0..m.parentCount()) |k| for (m.gridsIn(m.parentAt(k)), 0..) |g, gi| {
            if (g.id == id) return .{ .parent = m.parentAt(k), .index = gi };
        };
        return null;
    }

    /// Where point (`col`, `row`) of grid `gi` is, mm in the panel frame.
    pub fn gridPoint(m: *const Model, parent: Parent, gi: usize, col: f64, row: f64) geom.Point {
        if (m.fillFrame(parent, gi)) |ff| return ff.point(@intFromFloat(@max(0, @round(col))), @intFromFloat(@max(0, @round(row))));
        const go = m.gridOrigin(parent, gi);
        const sh = m.gridShape(parent, gi);
        if (sh.polar) |pol| {
            const ang = std.math.degreesToRadians(pol.start - col * sh.stepX());
            const r = @max(0, pol.radius + row * sh.stepY());
            return .{ .x = go.x + r * @cos(ang), .y = go.y + r * @sin(ang) };
        }
        return .{ .x = go.x + col * sh.stepX(), .y = go.y - row * sh.stepY() };
    }

    /// An array grid made as an object: its sketch (by index), the object,
    /// and where the sketch's origin is in the grid's parent's frame.
    fn arrayFrame(m: *const Model, parent: Parent, gi: usize) ?struct { sketch: usize, object: sketch_.GroupId, at: geom.Point, own: bool = false } {
        const g = m.gridsIn(parent)[gi];
        // Its own construction: no sketch.
        if (g.construction != null) return .{ .sketch = 0, .object = g.object orelse return null, .at = g.at, .own = true };
        const si = m.sketchIndex(g.sketch) orelse return null;
        const obj = g.object orelse return null;
        if (m.fillFrame(parent, gi) != null) return null;
        const space = switch (parent) {
            .space => |i| i,
            .panel => |pi| m.spaceOf(pi),
        };
        if (space >= m.spaces.items.len) return null;
        for (m.spaces.items[space].sketch_views.items) |v| if (v.sketch == g.sketch) {
            var o = m.posOf(v);
            if (parent == .panel) {
                const po = m.posOf(m.panels.items[parent.panel]);
                o = .{ .x = o.x - po.x, .y = o.y - po.y };
            }
            return .{ .sketch = si, .object = obj, .at = o };
        };
        return null;
    }

    /// Array grid `gi` given `shape` and point (0, 0) at `origin` (its
    /// parent's frame): its object's counts set (made again), then the
    /// object moved and sized so its cells' middles are those points. A
    /// polar array's angle between columns follows its count unless it
    /// goes part way round (then its sweep takes the angle); its first
    /// ring's radius is half its ring spacing, always.
    fn shapeArray(m: *Model, parent: Parent, gi: usize, shape: GridShape, origin: geom.Point) Error!void {
        const fr = m.arrayFrame(parent, gi) orelse return error.NoSuchItem;
        const sk = if (fr.own) &m.gridsIn(parent)[gi].construction.? else &m.sketches.items[fr.sketch].sketch;
        const obj = sk.groups.get(fr.object) catch return error.NoSuchItem;
        const polar = obj.kind == .polar_array;
        const old = m.gridsIn(parent)[gi].shape;
        if (shape.cols != old.cols) try m.arrayEdit(parent, gi, fr.sketch, fr.own, .{ .object_prop = .{ .object = fr.object, .name = "columns", .value = @floatFromInt(shape.cols) } });
        if (shape.rows != old.rows) try m.arrayEdit(parent, gi, fr.sketch, fr.own, .{ .object_prop = .{ .object = fr.object, .name = if (polar) "rings" else "rows", .value = @floatFromInt(shape.rows) } });
        const px = shape.pitch_x * shape.stretch_x;
        const py = shape.pitch_y * shape.stretch_y;
        const cols: f64 = @floatFromInt(shape.cols);
        const rows: f64 = @floatFromInt(shape.rows);
        const o: geom.Point = .{ .x = origin.x - fr.at.x, .y = origin.y - fr.at.y };
        const to: sketch_.composite.Placement = if (polar) blk: {
            const sweep = (sk.groups.get(fr.object) catch return error.NoSuchItem).prop("sweep") orelse 2 * std.math.pi;
            var step = sweep / cols;
            if (sweep < 2 * std.math.pi - 1e-9 and @abs(std.math.degreesToRadians(px) - step) > 1e-12) {
                step = std.math.degreesToRadians(px);
                try m.arrayEdit(parent, gi, fr.sketch, fr.own, .{ .object_prop = .{ .object = fr.object, .name = "sweep", .value = @min(2 * std.math.pi, step * cols) } });
            }
            const start = if (shape.polar) |pol| pol.start else 90;
            break :blk .{ .polar = .{ .c = o, .r = rows * py, .first = std.math.degreesToRadians(start) + step / 2 } };
        } else .{ .rect = .{ .x0 = o.x - px / 2, .x1 = o.x - px / 2 + cols * px, .y0 = o.y + py / 2 - rows * py, .y1 = o.y + py / 2 } };
        try m.arrayEdit(parent, gi, fr.sketch, fr.own, .{ .object_place = .{ .object = fr.object, .to = to } });
    }

    /// An edit to array grid `gi`'s geometry: its own construction's, or
    /// (an array in a sketch) sketch `si`'s.
    fn arrayEdit(m: *Model, parent: Parent, gi: usize, si: usize, own: bool, edit: SketchEdit) Error!void {
        if (!own) {
            _ = try m.editSketch(si, edit);
            return;
        }
        const g = &m.gridsIn(parent)[gi];
        const sk = &g.construction.?;
        const gpa = m.arena.child_allocator;
        switch (edit) {
            .object_prop => |e| {
                var remap: sketch_.composite.Remap = .{};
                sketch_.composite.setProp(sk, m.a(), e.object, e.name, e.value, &remap) catch |err| return compositeError(err);
                const obj = sk.groups.get(e.object) catch return error.BadSize;
                const n = struct {
                    fn f(o: *const sketch_.group.Group, name: []const u8) ?u32 {
                        const v = o.prop(name) orelse return null;
                        return @intFromFloat(@max(1, @round(v)));
                    }
                }.f;
                if (n(obj, "columns")) |c| g.shape.cols = c;
                if (n(obj, "rows") orelse n(obj, "rings")) |r| g.shape.rows = r;
            },
            else => _ = try applySketchEdit(sk, m.a(), gpa, edit),
        }
        _ = try sk.solve(gpa);
        m.revision += 1;
    }

    /// An array grid's shape and origin (in its parent's frame), from its
    /// sketch as solved; null for a grid of another kind, or one whose
    /// sketch or view is gone.
    pub fn arrayLayout(m: *const Model, parent: Parent, gi: usize) ?struct { shape: GridShape, origin: geom.Point } {
        const g = &m.gridsIn(parent)[gi];
        var sk: *const sketch_.Sketch = undefined;
        var o: geom.Point = undefined;
        if (g.construction) |*own| {
            // Its own construction, placed in its parent at `at`.
            sk = own;
            o = g.at;
        } else {
            const si = m.sketchIndex(g.sketch) orelse return null;
            sk = m.sketches.items[si].usedConst();
            const space = switch (parent) {
                .space => |i| i,
                .panel => |pi| m.spaceOf(pi),
            };
            if (space >= m.spaces.items.len) return null;
            var at: ?geom.Point = null;
            for (m.spaces.items[space].sketch_views.items) |v| if (v.sketch == g.sketch) {
                at = m.posOf(v);
                break;
            };
            o = at orelse return null;
            if (parent == .panel) {
                const po = m.posOf(m.panels.items[parent.panel]);
                o = .{ .x = o.x - po.x, .y = o.y - po.y };
            }
        }
        const refs = if (g.object) |ob| (sketch_.composite.arrayRefs(sk, ob) catch return null) else g.array orelse return null;
        const cells = sketch_.arrays.cells(sk, refs) catch return null;
        const cols: f64 = @floatFromInt(@max(1, g.shape.cols));
        const rows: f64 = @floatFromInt(@max(1, g.shape.rows));
        var sh = g.shape;
        sh.stretch_x = 1;
        sh.stretch_y = 1;
        switch (cells) {
            .polar => |p| {
                sh.pitch_x = std.math.radiansToDegrees(p.step);
                sh.pitch_y = p.r / rows;
                sh.polar = .{ .radius = sh.pitch_y / 2, .start = std.math.radiansToDegrees(p.first - p.step / 2) };
                return .{ .shape = sh, .origin = .{ .x = o.x + p.c.x, .y = o.y + p.c.y } };
            },
            .rect => |b| {
                sh.pitch_x = (b.x1 - b.x0) / cols;
                sh.pitch_y = (b.y1 - b.y0) / rows;
                sh.polar = null;
                return .{ .shape = sh, .origin = .{ .x = o.x + b.x0 + sh.pitch_x / 2, .y = o.y + b.y1 - sh.pitch_y / 2 } };
            },
        }
    }

    /// A grid fill's source (the owner, 2026-11-29): the tessellation
    /// whose corners are its points, in the sketch as this use of it has
    /// it, and where that sketch's origin is in the grid's parent's frame.
    pub const FillFrame = struct {
        sk: *const sketch_.Sketch,
        geom: sketch_.GeomId,
        t: sketch_.geometry.Tessellation,
        at: geom.Point,

        /// Its tiles' side, mm: what its points are apart.
        pub fn side(f: FillFrame) f64 {
            const sp = f.sk.vars.items[f.t.spacing];
            return switch (f.t.sides) {
                3 => sp * std.math.sqrt(3.0),
                6 => sp / std.math.sqrt(3.0),
                else => sp,
            };
        }

        /// Point (`col`, `row`) (a bind point's i and j), in the parent's
        /// frame, wherever the area is.
        pub fn point(f: FillFrame, col: u32, row: u32) geom.Point {
            const q = f.t.node(f.sk.vars.items, col, row) catch return f.at;
            return .{ .x = f.at.x + q.x, .y = f.at.y + q.y };
        }

        /// Its points inside its area now, into `a`.
        pub fn nodes(f: FillFrame, al: Allocator) Allocator.Error![]GridNode {
            const ns = try sketch_.tessellation.nodes(f.sk, al, f.t);
            const out = try al.alloc(GridNode, ns.len);
            for (ns, out) |n, *o| {
                const r = sketch_.geometry.Tessellation.nodeRef(n.i, n.j, n.k);
                o.* = .{ .col = r[0], .row = r[1], .at = .{ .x = f.at.x + n.at.x, .y = f.at.y + n.at.y } };
            }
            return out;
        }

        /// Its area less its margin, in the parent's frame: what its
        /// instances' shapes are clipped to.
        pub fn clip(f: FillFrame, al: Allocator) Allocator.Error!?geom.Region {
            const ar = (try sketch_.tessellation.area(f.sk, al, f.t)) orelse return null;
            const o = sketch_.tessellation.options(f.sk, f.t);
            const less = try geom.tessellate.areaLess(al, ar, o.margin, o.tol);
            return less.transformed(al, geom.Affine.translate(f.at.x, f.at.y)) catch error.OutOfMemory;
        }
    };

    /// A grid's point, by its name (column and row, or a grid fill's
    /// corner) and where it is in the parent's frame.
    pub const GridNode = struct { col: u32, row: u32, at: geom.Point };

    /// Grid `gi`'s source when it is a grid fill (its object a
    /// tessellation with `grid` set); null for any other grid.
    pub fn fillFrame(m: *const Model, parent: Parent, gi: usize) ?FillFrame {
        const g = m.gridsIn(parent)[gi];
        const obj = g.object orelse return null;
        const si = m.sketchIndex(g.sketch) orelse return null;
        const item = m.sketches.items[si];
        const at: geom.Point = switch (parent) {
            .space => |sp| blk: {
                if (sp >= m.spaces.items.len) return null;
                for (m.spaces.items[sp].sketch_views.items) |v| if (v.sketch == g.sketch) break :blk m.posOf(v);
                return null;
            },
            .panel => |pi| blk: {
                const p = m.panels.items[pi];
                if (p.sketch == g.sketch) break :blk .{ .x = p.sketch_at.x - m.posOf(p).x, .y = p.sketch_at.y - m.posOf(p).y };
                const sp = m.spaceOf(pi);
                if (sp >= m.spaces.items.len) return null;
                for (m.spaces.items[sp].sketch_views.items) |v| if (v.sketch == g.sketch) break :blk .{ .x = m.posOf(v).x - m.posOf(p).x, .y = m.posOf(v).y - m.posOf(p).y };
                return null;
            },
        };
        // Its own space shows the sketch as edited; elsewhere as accepted.
        const home = switch (parent) {
            .space => |sp| m.spaces.items[sp].home == g.sketch,
            .panel => false,
        };
        const sk: *const sketch_.Sketch = if (home) &item.sketch else item.usedConst();
        const mg = sketch_.composite.macroGeometry(sk, obj) orelse return null;
        const t = switch (sk.geometry.items[mg].kind) {
            .tessellation => |t| t,
            else => return null,
        };
        if (!t.grid) return null;
        return .{ .sk = sk, .geom = mg, .t = t, .at = at };
    }

    /// Grid `gi`'s points (a Cartesian or polar grid's every column and
    /// row, a grid fill's corners inside its area), into `a`.
    pub fn gridNodes(m: *const Model, al: Allocator, parent: Parent, gi: usize) Allocator.Error![]GridNode {
        if (m.fillFrame(parent, gi)) |ff| return ff.nodes(al);
        const sh = m.gridShape(parent, gi);
        const out = try al.alloc(GridNode, @as(usize, sh.cols) * sh.rows);
        for (0..sh.rows) |r| for (0..sh.cols) |c| {
            out[r * sh.cols + c] = .{ .col = @intCast(c), .row = @intCast(r), .at = m.gridPoint(parent, gi, @floatFromInt(c), @floatFromInt(r)) };
        };
        return out;
    }

    /// Grid `gi`'s point nearest `at` (its parent's frame), within
    /// `radius` mm.
    pub fn nearestGridNode(m: *const Model, parent: Parent, gi: usize, at: geom.Point, radius: f64) ?GridNode {
        var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
        defer scratch.deinit();
        var best: ?GridNode = null;
        var bd = radius;
        for (m.gridNodes(scratch.allocator(), parent, gi) catch return null) |n| {
            const d = std.math.hypot(n.at.x - at.x, n.at.y - at.y);
            if (d <= bd) {
                bd = d;
                best = n;
            }
        }
        return best;
    }

    /// Whether grid `gi` has point (`col`, `row`) now.
    pub fn gridHas(m: *const Model, parent: Parent, gi: usize, col: u32, row: u32) bool {
        if (m.fillFrame(parent, gi)) |ff| {
            var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
            defer scratch.deinit();
            for (ff.nodes(scratch.allocator()) catch return false) |n| if (n.col == col and n.row == row) return true;
            return false;
        }
        const sh = m.gridShape(parent, gi);
        return col < sh.cols and row < sh.rows;
    }

    /// Instances of grid fills whose corner has left the area (the
    /// outline drawn in, a margin widened): kept bound where the pattern
    /// puts the corner, a problem to fix (remove them, or leave them
    /// loose); back in place should the area grow again. Into `out`, as
    /// (parent, grid, instance).
    pub const Stranded = struct { parent: Parent, grid: usize, index: usize };
    pub fn strandedInstances(m: *const Model, al: Allocator, out: *std.ArrayList(Stranded)) Allocator.Error!void {
        for (0..m.parentCount()) |pk| {
            const parent = m.parentAt(pk);
            for (m.gridsIn(parent), 0..) |g, gi| {
                const ff = m.fillFrame(parent, gi) orelse continue;
                const ns = try ff.nodes(al);
                for (g.instances.items, 0..) |inst, ii| {
                    if (inst.loose != null) continue;
                    const there = for (ns) |n| {
                        if (n.col == inst.col and n.row == inst.row) break true;
                    } else false;
                    if (!there) try out.append(al, .{ .parent = parent, .grid = gi, .index = ii });
                }
            }
        }
    }

    /// Keeps a grid for each grid fill in each use of its sketch (a view
    /// in a space, a panel made from it), and drops grids whose
    /// tessellation is no longer a grid fill or no longer there. Run after
    /// every action, as dials' labels are kept.
    pub fn syncGridFills(m: *Model) Error!void {
        // Grids no longer wanted.
        for (0..m.parentCount()) |pk| {
            const parent = m.parentAt(pk);
            var gi: usize = m.gridsIn(parent).len;
            while (gi > 0) {
                gi -= 1;
                const g = m.gridsIn(parent)[gi];
                if (!g.fill) continue;
                if (m.fillFrame(parent, gi) == null) try m.removeGrid(parent, gi);
            }
        }
        for (m.sketches.items) |item| {
            const sk = &item.sketch;
            for (sk.geometry.items, 0..) |gm, gid| {
                if (gm.removed) continue;
                const t = switch (gm.kind) {
                    .tessellation => |t| t,
                    else => continue,
                };
                if (!t.grid) continue;
                const obj = sketch_.composite.objectOf(sk, @intCast(gid)) orelse continue;
                for (m.spaces.items, 0..) |sp, si| for (sp.sketch_views.items) |v| if (v.sketch == item.id) {
                    try m.ensureFillGrid(.{ .space = si }, item.id, obj);
                };
                for (m.panels.items, 0..) |p, pi| if (p.sketch == item.id) try m.ensureFillGrid(.{ .panel = pi }, item.id, obj);
            }
        }
    }

    fn ensureFillGrid(m: *Model, parent: Parent, sketch: ObjectId, obj: sketch_.GroupId) Error!void {
        for (m.gridsIn(parent)) |g| if (g.fill and g.sketch == sketch and g.object != null and g.object.? == obj) return;
        const gi = try m.addGrid(parent, .{ .x = 0, .y = 0 }, .{ .cols = 1, .rows = 1, .pitch_x = 1, .pitch_y = 1 });
        const g = &m.gridsIn(parent)[gi];
        g.sketch = sketch;
        g.object = obj;
        g.fill = true;
        if (m.fillFrame(parent, gi) == null) {
            _ = m.gridList(parent).orderedRemove(gi);
            return;
        }
        var name_buf: [32]u8 = undefined;
        const name = m.freshName(&name_buf, m.containerOf(parent), "Grid fill");
        try m.nameItem(&g, name);
    }

    /// Grid `gi`'s point (0, 0), mm in its parent's frame (an array's from
    /// its sketch).
    pub fn gridOrigin(m: *const Model, parent: Parent, gi: usize) geom.Point {
        if (m.arrayLayout(parent, gi)) |al| return al.origin;
        return m.gridsIn(parent)[gi].origin;
    }

    /// Adds an array to `parent` (a workspace, or a panel): a sketch of its
    /// geometry (see `sketch_.arrays`), viewed in the space at `at`, and a
    /// grid whose points are its cells' middles. Polar: `cols` round, `rows`
    /// rings, centred at `at`, out to `size.x` (its first border at angle
    /// `size.y`, degrees), over `sweep` degrees. Rectangular: its top-left
    /// cell's corner at `at`, `size` across and down. Returns the grid's
    /// index.
    /// Where a caption was put: its track.
    pub const Caption = struct { parent: Parent, region: usize };

    /// A caption from `from` (a point on a side, circle or arc, or one of
    /// those itself) of sketch view `view`: the sketch gains a leader
    /// (`sketch_.caption`), and a single
    /// track of text in `style` (`pitch` its line pitch, mm), `length` mm
    /// long, is held by its left edge (the leader running right) or its
    /// right edge, and its middle, to the leader's end, its text aligned
    /// toward it. The track is in the panel the end is over, else straight
    /// in the workspace.
    pub fn addCaption(m: *Model, view: ObjectId, from: sketch_.caption.From, style: StyleId, pitch: f64, length: f64) Error!Caption {
        if (!(pitch > 0) or !(length > 0)) return error.BadSize;
        var space: ?usize = null;
        var v: SketchInset = undefined;
        for (m.spaces.items, 0..) |sp, si| for (sp.sketch_views.items) |x| {
            if (x.id == view) {
                space = si;
                v = x;
            }
        };
        const si = space orelse return error.NoSuchItem;
        const ski = m.sketchIndex(v.sketch) orelse return error.NoSuchItem;
        const sk = &m.sketches.items[ski].sketch;
        const lead = sketch_.caption.addLeaderFrom(sk, m.a(), from, 3, 4) catch |e| return switch (e) {
            error.NotOnACurve => error.NotOnACurve,
            else => |x| x,
        };
        _ = try sk.solve(m.arena.child_allocator);
        m.sketches.items[ski].version +%= 1;
        // The leader is a connection, drawn in the sketch's figure in its
        // style (the document's "Leader").
        m.styleConnector(sk, lead.connector, try m.leaderStyle());
        _ = try m.sketchFigureFor(ski, true);
        try m.syncSketchFigures(m.sketches.items[ski].id);
        const e = try sk.point(lead.end);
        const at: geom.Point = .{ .x = m.posOf(v).x + e.x, .y = m.posOf(v).y + e.y };
        // The panel it is over.
        var parent: Parent = .{ .space = si };
        var off: geom.Point = .{ .x = 0, .y = 0 };
        for (m.panels.items, 0..) |pn, pi| {
            if (m.spaceOf(pi) != si) continue;
            const b = pn.box(m.posOf(pn));
            if (at.x >= b.x0 and at.x <= b.x1 and at.y >= b.y0 and at.y <= b.y1) {
                parent = .{ .panel = pi };
                off = m.posOf(pn);
            }
        }
        var name_buf: [32]u8 = undefined;
        const name = m.freshName(&name_buf, m.containerOf(parent), "Caption");
        const x0 = if (lead.right) at.x else at.x - length;
        const r = try m.addTracks(parent, .{
            .name = name,
            .origin = .{ .x = x0 - off.x, .y = at.y + pitch / 2 - off.y },
            .kind = .track,
            .style = style,
            .count = 1,
            .length = length / pitch,
            .pitch = pitch,
        });
        const region = &m.regionsIn(parent)[r];
        region.alignment = if (lead.right) .start else .end;
        const rid = region.id;
        // The caption is the sketch's: each use shows it.
        const cid = m.newId();
        region.caption = cid;
        try m.sketches.items[ski].captions.append(m.a(), .{ .id = cid, .name = m.nameOf(region), .end = lead.end, .right = lead.right, .style = style, .pitch = pitch, .length = length, .base = rid, .connector = @intCast(lead.connector) });
        _ = try m.addConstraint(.{ .a = .{ .object = rid, .feature = if (lead.right) .left else .right }, .b = .{ .object = view, .feature = .origin_x, .point = lead.end } });
        _ = try m.addConstraint(.{ .a = .{ .object = rid, .feature = .centre_y }, .b = .{ .object = view, .feature = .origin_y, .point = lead.end } });
        m.revision += 1;
        return .{ .parent = parent, .region = r };
    }

    pub fn addArray(m: *Model, parent: Parent, at: geom.Point, polar: bool, cols: u32, rows: u32, size: geom.Point, sweep: f64) Error!usize {
        if (!m.hasParent(parent)) return error.NoSuchItem;
        if (cols == 0 or rows == 0) return error.BadSize;
        var sk = try sketch_.Sketch.init(m.a());
        const obj = (if (polar)
            sketch_.composite.addPolar(&sk, m.a(), .{ .x = 0, .y = 0 }, size.x, std.math.degreesToRadians(size.y), std.math.degreesToRadians(sweep), cols, rows)
        else
            sketch_.composite.addRect(&sk, m.a(), .{ .x0 = 0, .y0 = -size.y, .x1 = size.x, .y1 = 0 }, cols, rows)) catch return error.BadSize;
        _ = try sk.solve(m.arena.child_allocator);
        const gi = try m.addGrid(parent, .{ .x = 0, .y = 0 }, .{ .cols = cols, .rows = rows, .pitch_x = 1, .pitch_y = 1 });
        const g = &m.gridsIn(parent)[gi];
        // Its own construction, in no sketch (the owner, 2026-12-01).
        g.construction = sk;
        g.object = obj;
        g.at = switch (parent) {
            .space => at,
            .panel => |pi| .{ .x = at.x - m.posOf(m.panels.items[pi]).x, .y = at.y - m.posOf(m.panels.items[pi]).y },
        };
        m.revision += 1;
        return gi;
    }

    /// What Add shape draws (the owner, 2026-12-02): an enclosed library
    /// object, or a regular polygon.
    pub const ShapeKind = enum { rect, round_rect, circle, ellipse, polygon };

    /// A shape's own construction: object `kind` filling box `b` (its
    /// frame's; a circle and a polygon round its middle, in its shorter
    /// side; a polygon of `sides` with a corner straight up), solved.
    fn shapeConstruction(m: *Model, kind: ShapeKind, b: geom.Box, sides: u32) Error!struct { sketch: sketch_.Sketch, object: sketch_.GroupId } {
        if (!(b.width() > 0 and b.height() > 0)) return error.BadSize;
        const al = m.a();
        var sk = try sketch_.Sketch.init(al);
        const c: geom.Point = .{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 };
        const r = @min(b.width(), b.height()) / 2;
        const lib = sketch_.library;
        const obj: sketch_.GroupId = switch (kind) {
            .rect => lib.addRect(&sk, al, .corners, b, false) catch |e| return libraryError(e),
            .round_rect => lib.addRoundRect(&sk, al, .corners, b, @min(3.0, r / 2), false) catch |e| return libraryError(e),
            .circle => sketch_.composite.objectOf(&sk, lib.addCircle(&sk, al, c, r, false) catch |e| return libraryError(e)) orelse return error.BadSize,
            .ellipse => sketch_.composite.objectOf(&sk, lib.addEllipse(&sk, al, c, .{ .x = b.x1, .y = c.y }, b.height() / 2, null, false) catch |e| return libraryError(e)) orelse return error.BadSize,
            .polygon => sketch_.composite.addPolygon(&sk, al, c, .{ .x = c.x, .y = c.y + r }, @max(3, sides), false) catch |e| return compositeError(e),
        };
        _ = try sk.solve(m.arena.child_allocator);
        return .{ .sketch = sk, .object = obj };
    }

    /// Adds a shaped container (the owner, 2026-12-02): `kind` filling box
    /// `b` (space `space`'s frame), straight on the space or, with `on`, on
    /// that panel there, its construction its own (in no sketch). A
    /// container (tracks and figures go in it; the text and tiles round it
    /// flow round its outline), but not a panel until promoted
    /// (`setPanelPromoted`). Returns its index among the panels.
    pub fn addShape(m: *Model, space: usize, on: ObjectId, kind: ShapeKind, b: geom.Box, sides: u32) Error!usize {
        if (space >= m.spaces.items.len) return error.NoSuchItem;
        if (on != .none and m.panelIndex(on) == null) return error.NoSuchItem;
        const local: geom.Box = .{ .x0 = 0, .y0 = 0, .x1 = b.width(), .y1 = b.height() };
        const made = try m.shapeConstruction(kind, local, sides);
        var name_buf: [64]u8 = undefined;
        const label = switch (kind) {
            .rect => "Rectangle",
            .round_rect => "RoundRect",
            .circle => "Circle",
            .ellipse => "Ellipse",
            .polygon => "Polygon",
        };
        const name = m.nextPanelName(&name_buf, m.spaces.items[space].id, label);
        const puid = CoreId.fresh();
        try m.setPlace(puid, .{ .x = b.x0, .y = b.y0 });
        try m.setName(puid, name);
        try m.panels.append(m.a(), .{
            .id = puid,
            .default_name = true,
            .space = m.spaces.items[space].id,
            .w = b.width(),
            .h = b.height(),
            .margins = .all(2),
            .construction = made.sketch,
            .object = made.object,
            .sketch_at = .{ .x = b.x0, .y = b.y0 },
            .promoted = false,
            .holder = on,
            .wrap = .ink,
        });
        const pi = m.panels.items.len - 1;
        try m.syncSketchPanel(pi);
        m.revision += 1;
        return pi;
    }

    /// Sets parameter `name` of shape `panel`'s object (`w`, `h`, `r`, `a`,
    /// `b`, `angle`; a polygon's `sides`): its outline follows, what is on
    /// it keeping where it is. A value its construction cannot take is
    /// refused, nothing changed.
    pub fn setShapeParam(m: *Model, panel: usize, name: []const u8, value: f64) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        const p = &m.panels.items[panel];
        const sk = if (p.construction) |*c| c else return error.NoSuchItem;
        const obj = p.object orelse return error.NoSuchItem;
        const g = sk.groups.get(obj) catch return error.NoSuchItem;
        const gpa = m.arena.child_allocator;
        const x0 = m.posOf(p).x;
        const y0 = m.posOf(p).y;
        if (g.kind == .library) {
            const pr = g.paramNamed(name) orelse return error.NoSuchItem;
            const v = if (pr.dimension == .angle) std.math.degreesToRadians(value) else value;
            sketch_.library.apply(sk, m.a(), gpa, obj, pr.id, v) catch |e| return libraryError(e);
        } else {
            if (g.prop(name) == null) return error.NoSuchItem;
            if (std.mem.eql(u8, name, "sides") and !(value >= 3 and value <= 64)) return error.BadValue;
            var remap: sketch_.composite.Remap = .{};
            sketch_.composite.setProp(sk, m.a(), obj, name, @round(value), &remap) catch |e| return compositeError(e);
            _ = try sk.solve(gpa);
        }
        try m.syncSketchPanel(panel);
        // A width or height grows from its bottom-left corner, as a
        // panel's always did.
        if (std.mem.eql(u8, name, "w") or std.mem.eql(u8, name, "h")) {
            const q = &m.panels.items[panel];
            const d: geom.Point = .{ .x = x0 - m.posOf(q).x, .y = y0 - m.posOf(q).y };
            if (d.x != 0 or d.y != 0) {
                q.sketch_at = .{ .x = q.sketch_at.x + d.x, .y = q.sketch_at.y + d.y };
                try m.syncSketchPanel(panel);
            }
        }
        m.revision += 1;
    }

    /// Promotes shape `panel` to a panel (`on`), a part a plan can make
    /// whose outline its process must hold, or takes it back to a plain
    /// shaped container.
    pub fn setPanelPromoted(m: *Model, panel: usize, on: bool) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        const p = &m.panels.items[panel];
        p.promoted = on;
        // A panel's default name says what it is now.
        if (p.default_name) {
            var buf: [64]u8 = undefined;
            const name = m.nextPanelName(&buf, p.space, if (on) "Panel" else "Shape");
            try m.nameItem(&m.panels.items[panel], name);
        }
        // Back to a shape: no plan makes it.
        if (!on) {
            const id = m.panels.items[panel].id;
            for (m.plans.items) |pl| {
                var kept: std.ArrayList(manufacture.Part) = .empty;
                for (pl.parts) |pt| if (pt.panel != id) try kept.append(m.a(), pt);
                if (kept.items.len != pl.parts.len) pl.parts = kept.items;
            }
        }
        m.revision += 1;
    }

    /// How text and tiles round shape `panel` flow round it (see
    /// `Panel.wrap`).
    pub fn setPanelWrap(m: *Model, panel: usize, wrap: Wrap, clearance: f64) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        if (!(clearance >= 0)) return error.BadSize;
        m.panels.items[panel].wrap = wrap;
        m.panels.items[panel].clearance = clearance;
        m.revision += 1;
    }

    /// Gives plain panel `p` (a w × h box, no sketch, no edge) its outline
    /// as a rectangle of its own construction, at its box (the owner,
    /// 2026-12-02: plain panels are promoted rectangles). The box is kept
    /// as it was, so nothing it holds moves.
    fn ownRectOutline(m: *Model, p: *Panel) Error!void {
        if (p.sketch != .none or p.edge != null or p.construction != null or p.space == .none) return;
        if (!(p.w > 0 and p.h > 0)) return;
        const made = try m.shapeConstruction(.rect, .{ .x0 = 0, .y0 = 0, .x1 = p.w, .y1 = p.h }, 4);
        p.construction = made.sketch;
        p.object = made.object;
        p.sketch_at = m.posOf(p);
    }

    /// Whether panel `p`'s own construction measures its size by `w` and
    /// `h` (a rectangle or round-rect).
    pub fn shapeSized(p: Panel) bool {
        const sk = if (p.construction) |*c| c else return false;
        const g = sk.groups.get(p.object orelse return false) catch return false;
        return g.kind == .library and g.paramNamed("w") != null and g.paramNamed("h") != null;
    }

    /// Panel `pi`'s outline in its own frame (from (0, 0) to (w, h)): its
    /// edge, else its box.
    pub fn panelOutline(m: *const Model, al: std.mem.Allocator, pi: usize) std.mem.Allocator.Error!geom.Region {
        const p = m.panels.items[pi];
        if (p.edge) |e| if (e.shapes.len > 0) return e.shapes[0].outline;
        return boxOutline(al, .{ .x0 = 0, .y0 = 0, .x1 = p.w, .y1 = p.h });
    }

    /// Panel `pi`'s ink area in its own frame (the owner, 2026-12-02:
    /// margins as an offset of the real outline): its outermost outline
    /// moved in by its smallest margin, and kept within its box less its
    /// margins where they differ side to side; a rectangle's is its box
    /// less its margins, exactly. Straight pieces within `tol`.
    pub fn inkRegion(m: *const Model, al: std.mem.Allocator, pi: usize, tol: f64) std.mem.Allocator.Error!geom.Region {
        const p = m.panels.items[pi];
        const local: geom.Box = .{ .x0 = 0, .y0 = 0, .x1 = p.w, .y1 = p.h };
        const inset = p.margins.inset(local);
        if (p.edge == null or p.edge.?.shapes.len == 0) {
            if (!(inset.width() > 0 and inset.height() > 0)) return .{ .wires = &.{} };
            return boxOutline(al, inset);
        }
        const outer: geom.Region = .{ .wires = p.edge.?.shapes[0].outline.wires[0..1] };
        const d = @min(@min(p.margins.left, p.margins.right), @min(p.margins.top, p.margins.bottom));
        var shrunk = try shrinkOutline(al, outer, d, tol);
        const even = p.margins.left == d and p.margins.right == d and p.margins.top == d and p.margins.bottom == d;
        if (!even and shrunk.wires.len > 0) {
            if (!(inset.width() > 0 and inset.height() > 0)) return .{ .wires = &.{} };
            const kept = geom.boolean.clip(al, &.{shrunk}, try boxOutline(al, inset)) catch return shrunk;
            shrunk = if (kept.len > 0) kept[0] else .{ .wires = &.{} };
        }
        return shrunk;
    }

    /// Grid `gi`'s extent, mm in its parent's frame: its cells' outer
    /// borders, half a step past its outer points; a polar grid's, the
    /// square round its outer ring.
    pub fn gridExtent(m: *const Model, parent: Parent, gi: usize) geom.Box {
        if (m.fillFrame(parent, gi)) |ff| {
            var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
            defer scratch.deinit();
            var b: geom.Box = .empty;
            for (ff.nodes(scratch.allocator()) catch &.{}) |n| b = b.addPoint(n.at);
            if (b.isEmpty()) b = geom.Box.empty.addPoint(ff.at);
            const h = ff.side() / 2;
            return .{ .x0 = b.x0 - h, .x1 = b.x1 + h, .y0 = b.y0 - h, .y1 = b.y1 + h };
        }
        const go = m.gridOrigin(parent, gi);
        const sh = m.gridShape(parent, gi);
        if (sh.polar) |pol| {
            const r = @max(0, pol.radius + (@as(f64, @floatFromInt(sh.rows)) - 0.5) * sh.stepY());
            return .{ .x0 = go.x - r, .x1 = go.x + r, .y0 = go.y - r, .y1 = go.y + r };
        }
        const w = @as(f64, @floatFromInt(sh.cols)) * sh.stepX();
        const h = @as(f64, @floatFromInt(sh.rows)) * sh.stepY();
        const x0 = go.x - sh.stepX() / 2;
        const y1 = go.y + sh.stepY() / 2;
        return .{ .x0 = x0, .x1 = x0 + w, .y0 = y1 - h, .y1 = y1 };
    }

    /// The stamp `id` of grid `gi`, by index.
    pub fn stampIndex(m: *const Model, parent: Parent, gi: usize, id: ObjectId) ?usize {
        for (m.gridsIn(parent)[gi].stamps.items, 0..) |st, i| if (st.id == id) return i;
        return null;
    }

    /// The box instance `ii` of grid `gi` takes, mm in the panel frame.
    pub fn instanceBox(m: *const Model, parent: Parent, gi: usize, ii: usize) ?geom.Box {
        const g = m.gridsIn(parent)[gi];
        const inst = g.instances.items[ii];
        const st = g.stamps.items[m.stampIndex(parent, gi, inst.stamp) orelse return null];
        const sh = m.gridShape(parent, gi);
        // A polar grid's spans do not grow the box (its steps are an angle
        // and a ring): the stamp's size, at the spanned points' middle.
        const polar = sh.polar != null or sh.fill;
        const w = if (polar) st.w else st.w + @as(f64, @floatFromInt(inst.cols - 1)) * sh.stepX();
        const h = if (polar) st.h else st.h + @as(f64, @floatFromInt(inst.rows - 1)) * sh.stepY();
        const c: geom.Point = inst.loose orelse blk: {
            const p = m.gridPoint(parent, gi, @as(f64, @floatFromInt(inst.col)) + @as(f64, @floatFromInt(inst.cols - 1)) / 2, @as(f64, @floatFromInt(inst.row)) + @as(f64, @floatFromInt(inst.rows - 1)) / 2);
            break :blk .{ .x = p.x + st.offset.x, .y = p.y + st.offset.y };
        };
        return .{ .x0 = c.x - w / 2, .x1 = c.x + w / 2, .y0 = c.y - h / 2, .y1 = c.y + h / 2 };
    }

    /// How far grid `gi` turns at point (`col`, `row`), radians
    /// anticlockwise: a polar grid's column from its first, a grid fill's
    /// pattern; nothing for a Cartesian grid.
    pub fn gridTurn(m: *const Model, parent: Parent, gi: usize, col: f64) f64 {
        if (m.fillFrame(parent, gi)) |ff| return ff.sk.vars.items[ff.t.angle];
        const sh = m.gridShape(parent, gi);
        if (sh.polar != null) return -std.math.degreesToRadians(col * sh.stepX());
        return 0;
    }

    /// Instance `ii` of grid `gi`'s shape to where it is drawn: its
    /// stamp's transform about its centre (or the stamp's pivot from it),
    /// then the turn its grid gives it about its grid point (its centre
    /// less the stamp's offset). Null when it has none.
    pub fn instanceMatrix(m: *const Model, parent: Parent, gi: usize, ii: usize) ?geom.Affine {
        const g = m.gridsIn(parent)[gi];
        const inst = g.instances.items[ii];
        const st = g.stamps.items[m.stampIndex(parent, gi, inst.stamp) orelse return null];
        const turn = if (st.turn and inst.loose == null) m.gridTurn(parent, gi, @as(f64, @floatFromInt(inst.col)) + @as(f64, @floatFromInt(inst.cols - 1)) / 2) else 0;
        if (st.xf.isIdentity() and turn == 0) return null;
        const box = m.instanceBox(parent, gi, ii) orelse return null;
        const c: geom.Point = .{ .x = (box.x0 + box.x1) / 2, .y = (box.y0 + box.y1) / 2 };
        const own = st.xf.about(.{ .x = c.x + st.pivot.x, .y = c.y + st.pivot.y });
        if (turn == 0) return own;
        return own.then((geom.Transform{ .rotate = turn }).about(.{ .x = c.x - st.offset.x, .y = c.y - st.offset.y }));
    }

    /// The grid and instance tile `id` is bound to, if any.
    pub fn gridInstanceOf(m: *const Model, id: TileId) ?struct { parent: Parent, grid: usize, index: usize } {
        for (0..m.parentCount()) |k| for (m.gridsIn(m.parentAt(k)), 0..) |g, gi| for (g.instances.items, 0..) |inst, ii| {
            if (inst.tile == id) return .{ .parent = m.parentAt(k), .grid = gi, .index = ii };
        };
        return null;
    }

    /// Adds a grid to panel `panel`, point (0, 0) at `origin`; returns its
    /// index.
    pub fn addGrid(m: *Model, parent: Parent, origin: geom.Point, shape: GridShape) Error!usize {
        if (!m.hasParent(parent)) return error.NoSuchItem;
        if (shape.cols == 0 or shape.rows == 0 or !(shape.pitch_x > 0 and shape.pitch_y > 0) or !(shape.stretch_x > 0 and shape.stretch_y > 0)) return error.BadSize;
        var name_buf: [32]u8 = undefined;
        const name = m.freshName(&name_buf, m.containerOf(parent), "Grid");
        const list = m.gridList(parent);
        try list.append(m.a(), .{ .id = m.newId(), .default_name = true, .origin = origin, .shape = shape });
        try m.nameItem(&list.items[list.items.len - 1], name);
        m.revision += 1;
        return list.items.len - 1;
    }

    /// Adds a grid to panel `panel` that follows grid `source` (on any
    /// panel), point (0, 0) at `origin`; returns its index.
    pub fn addLinkedGrid(m: *Model, parent: Parent, origin: geom.Point, source: ObjectId) Error!usize {
        const at = m.findGrid(source) orelse return error.NoSuchObject;
        const gi = try m.addGrid(parent, origin, m.gridShape(at.parent, at.index));
        m.gridsIn(parent)[gi].link = source;
        return gi;
    }

    /// What to do with instances on points a grid no longer has.
    pub const Dropped = enum { remove, leave };

    /// Changes grid `gi`'s shape (a grid that follows another takes this
    /// as its own and stops following). Instances on points it no longer
    /// has, on it and on every grid following it, are removed or left in
    /// place, unbound, as `dropped` says.
    pub fn setGridShape(m: *Model, parent: Parent, gi: usize, shape: GridShape, dropped: Dropped) Error!void {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        if (shape.cols == 0 or shape.rows == 0 or !(shape.pitch_x > 0 and shape.pitch_y > 0) or !(shape.stretch_x > 0 and shape.stretch_y > 0)) return error.BadSize;
        // A grid fill's points are its tessellation's: set there.
        if (m.fillFrame(parent, gi) != null) return error.BadSize;
        const id = m.gridsIn(parent)[gi].id;
        // Settle the ones about to lose their points first, at their places
        // under the old shape.
        for (0..m.parentCount()) |pk| for (m.gridsIn(m.parentAt(pk)), 0..) |*g, gj| {
            const pi = m.parentAt(pk);
            if (!(pi.eql(parent) and gj == gi) and !m.follows(g.*, id)) continue;
            var ii: usize = 0;
            while (ii < g.instances.items.len) {
                const inst = g.instances.items[ii];
                const off = inst.loose == null and (inst.col + inst.cols > shape.cols or inst.row + inst.rows > shape.rows);
                if (!off) {
                    ii += 1;
                    continue;
                }
                switch (dropped) {
                    .leave => {
                        const b = m.instanceBox(pi, gj, ii).?;
                        g.instances.items[ii].loose = .{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 };
                        ii += 1;
                    },
                    .remove => {
                        m.tile(inst.tile).removed = true;
                        _ = g.instances.orderedRemove(ii);
                    },
                }
            }
        };
        if (m.arrayFrame(parent, gi) != null) {
            // An array's shape is its sketch's: the object is set to it.
            try m.shapeArray(parent, gi, shape, m.gridOrigin(parent, gi));
            m.revision += 1;
            return;
        }
        const g = &m.gridsIn(parent)[gi];
        g.shape = shape;
        g.link = .none;
        m.revision += 1;
    }

    /// Whether grid `g` follows grid `id`, directly or through others.
    fn follows(m: *const Model, g: Grid, id: ObjectId) bool {
        var link = g.link;
        var hops: usize = 0;
        while (link != .none and hops < 16) : (hops += 1) {
            if (link == id) return true;
            const at = m.findGrid(link) orelse return false;
            link = m.gridsIn(at.parent)[at.index].link;
        }
        return false;
    }

    /// Moves grid `gi`'s point (0, 0) to `origin`.
    pub fn moveGrid(m: *Model, parent: Parent, gi: usize, origin: geom.Point) Error!void {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        if (m.fillFrame(parent, gi) != null) return error.BadSize;
        if (m.arrayFrame(parent, gi) != null) {
            // An array's points are its sketch's: the object is moved.
            try m.shapeArray(parent, gi, m.gridShape(parent, gi), origin);
            m.revision += 1;
            return;
        }
        m.gridsIn(parent)[gi].origin = origin;
        m.revision += 1;
    }

    /// Removes grid `gi` and its instances. Grids following it keep its
    /// shape as their own.
    pub fn removeGrid(m: *Model, parent: Parent, gi: usize) Error!void {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        const id = m.gridsIn(parent)[gi].id;
        const shape = m.gridShape(parent, gi);
        for (m.panels.items) |*p| for (p.grids.items) |*g| if (g.link == id) {
            g.shape = shape;
            g.link = .none;
        };
        const g = m.gridList(parent).orderedRemove(gi);
        for (g.instances.items) |inst| m.tile(inst.tile).removed = true;
        m.revision += 1;
    }

    /// Adds a stamp to grid `gi`; returns its index.
    pub fn addStamp(m: *Model, parent: Parent, gi: usize, stamp: Stamp) Error!usize {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        if (m.protoIndex(stamp.prototype) == null) return error.NoSuchPrototype;
        if (!(stamp.w > 0 and stamp.h > 0)) return error.BadSize;
        if (stamp.sketch != .none and m.sketchIndex(stamp.sketch) == null) return error.NoSuchItem;
        var st = stamp;
        st.id = m.newId();
        st.name = try m.a().dupe(u8, stamp.name);
        st.params = try m.dupeParams(stamp.params);
        const g = &m.gridsIn(parent)[gi];
        try g.stamps.append(m.a(), st);
        m.revision += 1;
        return g.stamps.items.len - 1;
    }

    /// Changes stamp `si` of grid `gi` (its prototype, role, size, offset
    /// or name), and with it every instance of it.
    pub fn setStamp(m: *Model, parent: Parent, gi: usize, si: usize, stamp: Stamp) Error!void {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        const g = &m.gridsIn(parent)[gi];
        if (si >= g.stamps.items.len) return error.NoSuchItem;
        if (m.protoIndex(stamp.prototype) == null) return error.NoSuchPrototype;
        if (!(stamp.w > 0 and stamp.h > 0)) return error.BadSize;
        if (stamp.sketch != .none and m.sketchIndex(stamp.sketch) == null) return error.NoSuchItem;
        var st = stamp;
        st.id = g.stamps.items[si].id;
        st.name = try m.a().dupe(u8, stamp.name);
        st.params = try m.dupeParams(stamp.params);
        // The tiles take the stamp's new prototype, but for those given
        // one of their own (an ENTER key among the keys).
        const was = g.stamps.items[si].prototype;
        g.stamps.items[si] = st;
        for (g.instances.items) |inst| if (inst.stamp == st.id and m.tileConst(inst.tile).prototype == was) {
            m.tile(inst.tile).prototype = st.prototype;
        };
        m.revision += 1;
    }

    /// Removes stamp `si` of grid `gi` and its instances.
    pub fn removeStamp(m: *Model, parent: Parent, gi: usize, si: usize) Error!void {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        const g = &m.gridsIn(parent)[gi];
        if (si >= g.stamps.items.len) return error.NoSuchItem;
        const st = g.stamps.orderedRemove(si);
        var ii: usize = 0;
        while (ii < g.instances.items.len) {
            if (g.instances.items[ii].stamp == st.id) {
                m.tile(g.instances.items[ii].tile).removed = true;
                _ = g.instances.orderedRemove(ii);
            } else ii += 1;
        }
        m.revision += 1;
    }

    /// The first free designator `prefix` followed by a number.
    fn freeDesignator(m: *Model, prefix: []const u8, buf: []u8) []const u8 {
        return m.freshName(buf, .keys, prefix);
    }

    /// The instance of stamp `stamp` on point (`col`, `row`) of grid `gi`,
    /// by index (one spanning it counts).
    pub fn instanceAt(m: *const Model, parent: Parent, gi: usize, stamp: ObjectId, col: u32, row: u32) ?usize {
        for (m.gridsIn(parent)[gi].instances.items, 0..) |inst, ii| {
            if (inst.stamp != stamp or inst.loose != null) continue;
            if (col >= inst.col and col < inst.col + inst.cols and row >= inst.row and row < inst.row + inst.rows) return ii;
        }
        return null;
    }

    /// Makes a tile of stamp `si` and binds it to point (`col`, `row`) of
    /// grid `gi`; returns the tile. A point already holding an instance of
    /// the stamp is refused.
    pub fn addInstance(m: *Model, parent: Parent, gi: usize, si: usize, col: u32, row: u32) Error!TileId {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        const st = blk: {
            const g = m.gridsIn(parent)[gi];
            if (si >= g.stamps.items.len) return error.NoSuchItem;
            break :blk g.stamps.items[si];
        };
        if (!m.gridHas(parent, gi, col, row)) return error.NoSuchItem;
        if (m.instanceAt(parent, gi, st.id, col, row) != null) return error.NoRoom;
        var buf: [48]u8 = undefined;
        const prefix: []const u8 = switch (st.role) {
            .part => "K",
            .hole => "H",
            .legend => "L",
        };
        const id = try m.addTile(.{ .designator = m.freeDesignator(prefix, &buf), .prototype = st.prototype });
        try m.gridsIn(parent)[gi].instances.append(m.a(), .{ .tile = id, .stamp = st.id, .col = col, .row = row });
        m.revision += 1;
        return id;
    }

    /// Fills every point of grid `gi` not holding an instance of stamp
    /// `si` with one; returns how many were made.
    pub fn fillGrid(m: *Model, parent: Parent, gi: usize, si: usize) Error!usize {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        const sh = m.gridShape(parent, gi);
        const g = m.gridsIn(parent)[gi];
        if (si >= g.stamps.items.len) return error.NoSuchItem;
        const sid = g.stamps.items[si].id;
        _ = sh;
        var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
        defer scratch.deinit();
        var n: usize = 0;
        for (try m.gridNodes(scratch.allocator(), parent, gi)) |p| {
            if (m.instanceAt(parent, gi, sid, p.col, p.row) != null) continue;
            _ = try m.addInstance(parent, gi, si, p.col, p.row);
            n += 1;
        }
        return n;
    }

    /// Sets how many points instance `ii` spans, from its point right and
    /// down. Instances of the same stamp on the points it newly covers are
    /// removed; refused past the grid's edge.
    pub fn setInstanceSpan(m: *Model, parent: Parent, gi: usize, ii: usize, cols: u32, rows: u32) Error!void {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        const sh = m.gridShape(parent, gi);
        var g = &m.gridsIn(parent)[gi];
        if (ii >= g.instances.items.len) return error.NoSuchItem;
        const inst = g.instances.items[ii];
        // A grid fill's corners are no columns and rows: no spans.
        if (sh.fill and (cols != 1 or rows != 1)) return error.BadSize;
        if (!sh.fill and (cols == 0 or rows == 0 or inst.col + cols > sh.cols or inst.row + rows > sh.rows)) return error.BadSize;
        const tile_id = inst.tile;
        var k: usize = 0;
        while (k < g.instances.items.len) {
            const o = g.instances.items[k];
            const covered = o.tile != tile_id and o.stamp == inst.stamp and o.loose == null and
                o.col >= inst.col and o.col < inst.col + cols and o.row >= inst.row and o.row < inst.row + rows;
            if (covered) {
                m.tile(o.tile).removed = true;
                _ = g.instances.orderedRemove(k);
            } else k += 1;
        }
        for (g.instances.items) |*o| if (o.tile == tile_id) {
            o.cols = cols;
            o.rows = rows;
        };
        m.revision += 1;
    }

    /// Puts an instance of stamp `si` on the `cols` × `rows` points from
    /// (`col`, `row`). What of the stamp already lies there makes way: the
    /// first such instance (its labels with it) is moved and stretched to
    /// the block, the rest removed; with none, a new one is made. Returns
    /// its tile.
    pub fn placeInstance(m: *Model, parent: Parent, gi: usize, si: usize, col: u32, row: u32, cols: u32, rows: u32) Error!TileId {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        const sh = m.gridShape(parent, gi);
        if (sh.fill) {
            if (cols != 1 or rows != 1 or !m.gridHas(parent, gi, col, row)) return error.BadSize;
        } else if (cols == 0 or rows == 0 or col + cols > sh.cols or row + rows > sh.rows) return error.BadSize;
        const g = &m.gridsIn(parent)[gi];
        if (si >= g.stamps.items.len) return error.NoSuchItem;
        const sid = g.stamps.items[si].id;
        var kept: ?TileId = null;
        var k: usize = 0;
        while (k < g.instances.items.len) {
            const o = g.instances.items[k];
            const meets = o.stamp == sid and o.loose == null and o.col < col + cols and col < o.col + o.cols and o.row < row + rows and row < o.row + o.rows;
            if (!meets) {
                k += 1;
                continue;
            }
            if (kept == null) {
                kept = o.tile;
                g.instances.items[k].col = col;
                g.instances.items[k].row = row;
                g.instances.items[k].cols = cols;
                g.instances.items[k].rows = rows;
                k += 1;
            } else {
                m.tile(o.tile).removed = true;
                _ = g.instances.orderedRemove(k);
            }
        }
        if (kept) |t| {
            m.revision += 1;
            return t;
        }
        const id = try m.addInstance(parent, gi, si, col, row);
        const gg = &m.gridsIn(parent)[gi];
        gg.instances.items[gg.instances.items.len - 1].cols = cols;
        gg.instances.items[gg.instances.items.len - 1].rows = rows;
        return id;
    }

    /// Binds instance `ii` to point (`col`, `row`) (an unbound one too).
    pub fn bindInstance(m: *Model, parent: Parent, gi: usize, ii: usize, col: u32, row: u32) Error!void {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        const sh = m.gridShape(parent, gi);
        const g = &m.gridsIn(parent)[gi];
        if (ii >= g.instances.items.len) return error.NoSuchItem;
        const inst = &g.instances.items[ii];
        if (sh.fill) {
            if (!m.gridHas(parent, gi, col, row)) return error.BadSize;
        } else if (col + inst.cols > sh.cols or row + inst.rows > sh.rows) return error.BadSize;
        inst.col = col;
        inst.row = row;
        inst.loose = null;
        m.revision += 1;
    }

    /// Leaves instance `ii` where it is, no longer bound to its point.
    pub fn unbindInstance(m: *Model, parent: Parent, gi: usize, ii: usize) Error!void {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        if (ii >= m.gridsIn(parent)[gi].instances.items.len) return error.NoSuchItem;
        const b = m.instanceBox(parent, gi, ii) orelse return error.NoSuchItem;
        m.gridsIn(parent)[gi].instances.items[ii].loose = .{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 };
        m.revision += 1;
    }

    /// Removes instance `ii` of grid `gi` and its tile.
    pub fn removeInstance(m: *Model, parent: Parent, gi: usize, ii: usize) Error!void {
        if (!m.hasParent(parent) or gi >= m.gridsIn(parent).len) return error.NoSuchItem;
        const g = &m.gridsIn(parent)[gi];
        if (ii >= g.instances.items.len) return error.NoSuchItem;
        const inst = g.instances.orderedRemove(ii);
        m.tile(inst.tile).removed = true;
        m.revision += 1;
    }

    // Tile tracks.

    /// Adds a track to prototype `id`, and so to every tile made from it;
    /// returns the track's ID. Names are unique within a prototype.
    pub fn addPrototypeTrack(m: *Model, id: PrototypeId, track: TileTrack) Error!ObjectId {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const p = m.proto(id);
        for (p.tracks) |tt| if (std.mem.eql(u8, tt.name, track.name)) return error.DuplicateTrack;
        const list = try m.a().alloc(TileTrack, p.tracks.len + 1);
        @memcpy(list[0..p.tracks.len], p.tracks);
        var t = track;
        t.id = m.newId();
        t.name = try m.a().dupe(u8, track.name);
        list[p.tracks.len] = t;
        p.tracks = list;
        m.revision += 1;
        return t.id;
    }

    /// Changes track `track` of prototype `id` (its name, place, direction,
    /// style or alignment); every tile's content in it stays.
    pub fn setPrototypeTrack(m: *Model, id: PrototypeId, track: ObjectId, to: TileTrack) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const p = m.proto(id);
        const list = try m.a().dupe(TileTrack, p.tracks);
        for (list) |*tt| if (tt.id == track) {
            tt.* = to;
            tt.id = track;
            tt.name = try m.a().dupe(u8, to.name);
            tt.colour_slot = try m.a().dupe(u8, to.colour_slot);
            tt.text = try m.a().dupe(u8, to.text);
            p.tracks = list;
            m.revision += 1;
            return;
        };
        return error.NoSuchTrack;
    }

    /// Adds a table to prototype `id` (plan 4): in the face less `inset`,
    /// `columns` across and `rows` down (each row as tall as it needs), its
    /// cells tracks in style `style` named `names` (row by row; missing or
    /// empty ones "<name> <row>.<column>"), so a build sheet's columns of
    /// those names fill them; rules in pen `pen`, under its first row.
    /// Returns the table's ID.
    pub fn addPrototypeTable(m: *Model, id: PrototypeId, name: []const u8, inset: Sides, columns: []const TableColumn, rows: u32, style: StyleId, cell_names: []const []const u8, pen: ObjectId) Error!ObjectId {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        if (columns.len == 0 or rows == 0) return error.BadSize;
        const al = m.a();
        const p = m.proto(id);
        const tid = m.newId();
        const heights = try al.alloc(f64, rows);
        @memset(heights, 0);
        const tables = try al.alloc(TileTable, p.tables.len + 1);
        @memcpy(tables[0..p.tables.len], p.tables);
        tables[p.tables.len] = .{ .id = tid, .name = try al.dupe(u8, name), .place = .{ .inset = inset }, .columns = try al.dupe(TableColumn, columns), .rows = heights, .pen = pen };
        var tracks: std.ArrayList(TileTrack) = .empty;
        try tracks.appendSlice(al, p.tracks);
        for (0..rows) |r| for (0..columns.len) |c| {
            const k = r * columns.len + c;
            const given = if (k < cell_names.len) std.mem.trim(u8, cell_names[k], " ") else "";
            const nm = if (given.len > 0) try al.dupe(u8, given) else try std.fmt.allocPrint(al, "{s} {d}.{d}", .{ name, r + 1, c + 1 });
            try tracks.append(al, .{ .id = m.newId(), .name = nm, .style = style, .alignment = if (c == 0) .start else .end, .cell = .{ .table = tid, .row = @intCast(r), .col = @intCast(c) } });
        };
        p.tables = tables;
        p.tracks = tracks.items;
        // Its build sheets gain a column for each cell.
        try m.addCellColumns(id);
        try m.syncSheets();
        m.revision += 1;
        return tid;
    }

    /// Prototype `id`'s build sheets: a column for each of its table cells
    /// that has none (and no text of its own).
    fn addCellColumns(m: *Model, id: PrototypeId) Error!void {
        // A back face's cells go in its front's sheets.
        const front = if (m.proto(id).back_of != .none) m.proto(id).back_of else id;
        for (m.sheets.items) |sh| {
            const b = sh.build orelse continue;
            if (b.prototype != front) continue;
            for (m.proto(id).tracks) |tt| {
                if (tt.cell == null or tt.text.len > 0) continue;
                const has = for (0..sh.columnCount()) |_ci| { const c = sh.titleCell(_ci);
                    if (LegendSheet.titleIs(c.text(), tt.name)) break true;
                } else false;
                if (has) continue;
                try m.addSheetColumn(sh.id, null, tt.name);
            }
        }
    }

    /// Sets prototype `id`'s table `table` (its box, columns, rows' heights,
    /// pen, rules, padding). More columns or rows add cells (tracks named
    /// "<table> r.c", in the style of its first cell); fewer remove the
    /// cells past them.
    pub fn setPrototypeTable(m: *Model, id: PrototypeId, table: ObjectId, to: TileTable) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        if (to.columns.len == 0 or to.rows.len == 0) return error.BadSize;
        const al = m.a();
        const p = m.proto(id);
        const list = try al.dupe(TileTable, p.tables);
        for (list) |*t| if (t.id == table) {
            const old_cols = t.columns.len;
            const old_rows = t.rows.len;
            t.* = to;
            t.id = table;
            t.name = try al.dupe(u8, to.name);
            t.columns = try al.dupe(TableColumn, to.columns);
            t.rows = try al.dupe(f64, to.rows);
            p.tables = list;
            if (old_cols != to.columns.len or old_rows != to.rows.len) {
                var style: StyleId = .none;
                var tracks: std.ArrayList(TileTrack) = .empty;
                for (p.tracks) |tt| {
                    if (tt.cell) |c| if (c.table == table) {
                        if (style == .none) style = tt.style;
                        if (c.row >= to.rows.len or c.col >= to.columns.len) continue;
                    };
                    try tracks.append(al, tt);
                }
                for (0..to.rows.len) |r| for (0..to.columns.len) |c| {
                    if (r < old_rows and c < old_cols) continue;
                    const nm = try std.fmt.allocPrint(al, "{s} {d}.{d}", .{ t.name, r + 1, c + 1 });
                    try tracks.append(al, .{ .id = m.newId(), .name = nm, .style = style, .alignment = if (c == 0) .start else .end, .cell = .{ .table = table, .row = @intCast(r), .col = @intCast(c) } });
                };
                p.tracks = tracks.items;
                try m.addCellColumns(id);
                try m.syncSheets();
            }
            m.revision += 1;
            return;
        };
        return error.NoSuchObject;
    }

    /// Removes prototype `id`'s table `table` and its cells.
    pub fn removePrototypeTable(m: *Model, id: PrototypeId, table: ObjectId) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const al = m.a();
        const p = m.proto(id);
        var tables: std.ArrayList(TileTable) = .empty;
        for (p.tables) |t| if (t.id != table) try tables.append(al, t);
        if (tables.items.len == p.tables.len) return error.NoSuchObject;
        var tracks: std.ArrayList(TileTrack) = .empty;
        for (p.tracks) |tt| {
            if (tt.cell) |c| if (c.table == table) continue;
            try tracks.append(al, tt);
        }
        p.tables = tables.items;
        p.tracks = tracks.items;
        try m.syncSheets();
        m.revision += 1;
    }

    /// Sets prototype `id`'s colour slots (plan 3): names unique and not
    /// empty, else `BadName`.
    pub fn setPrototypeColours(m: *Model, id: PrototypeId, slots: []const ColourSlot) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const list = try m.a().alloc(ColourSlot, slots.len);
        for (slots, list, 0..) |sl, *o, i| {
            if (std.mem.trim(u8, sl.name, " ").len == 0) return error.BadName;
            for (slots[0..i]) |prev| if (std.mem.eql(u8, prev.name, sl.name)) return error.BadName;
            o.* = .{ .name = try m.a().dupe(u8, sl.name), .color = sl.color };
        }
        m.proto(id).colours = list;
        try m.syncSheets();
        m.revision += 1;
    }

    /// Removes track `track` from prototype `id`. Tiles keep what they had
    /// in it, unshown.
    pub fn removePrototypeTrack(m: *Model, id: PrototypeId, track: ObjectId) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const p = m.proto(id);
        var list: std.ArrayList(TileTrack) = .empty;
        var found = false;
        for (p.tracks) |tt| {
            if (tt.id == track) found = true else try list.append(m.a(), tt);
        }
        if (!found) return error.NoSuchTrack;
        p.tracks = list.items;
        m.revision += 1;
    }

    /// The track of tile `tile`'s prototype called `name`.
    pub fn tileTrackNamed(m: *const Model, tile_id: TileId, name: []const u8) ?ObjectId {
        for (m.prototypeOf(tile_id).tracks) |tt| if (std.mem.eql(u8, tt.name, name)) return tt.id;
        if (m.backOf(tile_id)) |b| for (b.tracks) |tt| if (std.mem.eql(u8, tt.name, name)) return tt.id;
        return null;
    }

    /// Tile `tile_id`'s back face's prototype, if its prototype has one.
    pub fn backOf(m: *const Model, tile_id: TileId) ?*const TilePrototype {
        const b = m.prototypeOf(tile_id).back;
        if (b == .none or m.protoIndex(b) == null) return null;
        return m.proto(b);
    }

    /// Tile `tile_id`'s track `track`, on its front or its back.
    pub fn tileTrackOf(m: *const Model, tile_id: TileId, track: ObjectId) ?TileTrack {
        for (m.prototypeOf(tile_id).tracks) |tt| if (tt.id == track) return tt;
        if (m.backOf(tile_id)) |b| for (b.tracks) |tt| if (tt.id == track) return tt;
        return null;
    }

    /// Gives prototype `id` a back face: a new prototype "<name> back" of
    /// its sizes and insets, no tracks yet. Returns it (its existing one if
    /// it has one).
    pub fn addBackFace(m: *Model, id: PrototypeId) Error!PrototypeId {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const p = m.proto(id).*;
        if (p.back != .none and m.protoIndex(p.back) != null) return p.back;
        if (p.back_of != .none) return error.BadValue;
        const name = try std.fmt.allocPrint(m.a(), "{s} back", .{m.nameOf(p)});
        var b: TilePrototype = .{ .unit = p.unit, .expand = p.expand, .widths = p.widths, .heights = p.heights, .body_inset = p.body_inset, .face_inset = p.face_inset, .back_of = id };
        b.id = .none;
        const bid = try m.addPrototype(name, b);
        m.proto(id).back = bid;
        m.revision += 1;
        return bid;
    }


    /// Where track `track` is among tile `tile_id`'s prototype's tracks.
    pub fn tileTrackIndex(m: *const Model, tile_id: TileId, track: ObjectId) ?usize {
        for (m.prototypeOf(tile_id).tracks, 0..) |tt, k| if (tt.id == track) return k;
        return null;
    }

    /// Tile `tile_id`'s content in track `track`, if it has any.
    pub fn tileFlow(m: *const Model, tile_id: TileId, track: ObjectId) ?*TileFlow {
        const t = &m.tiles.items[m.tileIndex(tile_id) orelse return null];
        for (t.flows.items) |*f| if (f.track == track) return f;
        return null;
    }

    /// Sets the content of tile `tile_id`'s track called `name` (see
    /// `setTileTrackText`).
    pub fn setTrackText(m: *Model, tile_id: TileId, name: []const u8, text: []const u8) Error!void {
        if (m.tileIndex(tile_id) == null) return error.NoSuchTile;
        return m.setTileTrackText(tile_id, m.tileTrackNamed(tile_id, name) orelse return error.NoSuchTrack, text);
    }

    /// Tile `tile_id`'s content in track `track` as text, as
    /// `setTileTrackText` takes it: its runs, a newline for each hard
    /// break. Allocated with `al`.
    pub fn tileTrackText(m: *const Model, al: Allocator, tile_id: TileId, track: ObjectId) Allocator.Error![]u8 {
        const f = m.tileFlow(tile_id, track) orelse return al.alloc(u8, 0);
        return itemsText(al, f.items.items);
    }

    /// Content as plain text: its runs' markup, a newline for each break
    /// (tiles left out). The one reading of a slot or a text holder.
    pub fn itemsText(al: Allocator, items: []const Item) Allocator.Error![]u8 {
        var out: std.ArrayList(u8) = .empty;
        for (items) |it| switch (it.what) {
            .run => |r| try out.appendSlice(al, r.content),
            .hard_break, .paragraph => try out.append(al, '\n'),
            .table => |t| try t.writeMarkdown(al, &out),
            .tile => {},
        };
        return out.toOwnedSlice(al);
    }

    /// `items` made `text`: runs in `style`, a hard break at each newline.
    /// The one writing of a slot or a text holder.
    fn setItemsText(m: *Model, items: *std.ArrayList(Item), style: StyleId, text: []const u8) Error!void {
        items.* = .empty;
        var lines = std.mem.splitScalar(u8, text, '\n');
        var first = true;
        while (lines.next()) |line| {
            if (!first) try items.append(m.a(), .{ .what = .hard_break });
            first = false;
            if (line.len > 0) try items.append(m.a(), .{ .what = .{ .run = .{ .style = style, .content = try m.a().dupe(u8, line) } } });
        }
        m.revision += 1;
    }

    /// Sets tile `tile_id`'s content in its prototype's track `track` to
    /// `text`: runs in the track's style, a hard break at each newline.
    /// Where a legend sheet drives that slot, its cell is set instead.
    pub fn setTileTrackText(m: *Model, tile_id: TileId, track: ObjectId, text: []const u8) Error!void {
        if (m.tileIndex(tile_id) == null) return error.NoSuchTile;
        const tt = m.tileTrackOf(tile_id, track) orelse return error.NoSuchTrack;
        // A slot an expression drives: typed into the one cell it names.
        if (m.slotBinding(tile_id, track)) |k| return m.typeIntoBound(k, text);
        if (m.sequenceCellOf(tile_id, track)) |c| {
            return m.applySheetBlock(c.sheet, &.{.{ .cell = .{ .row = c.row, .col = c.col, .text = try m.a().dupe(u8, text) } }});
        }
        if (m.sheetCellOf(tile_id, tt.name)) |c| {
            try m.sheets.items[c.sheet].setDataCell(m.a(), c.row, c.col, try m.a().dupe(u8, text));
            try m.syncSheets();
            m.revision += 1;
            return;
        }
        try m.writeSlot(tile_id, track, text);
    }

    /// Sets a slot's content as `setTileTrackText` does, whatever drives it.
    /// A slot a sheet drives set to `text`, as `writeSlot`, but emptied
    /// by dropping the tile's flow for it: a slot's content is then a
    /// function of its cell (no flow and an empty one read alike, and
    /// undoing a sheet edit by its inverse gives the model back exactly).
    fn writeDrivenSlot(m: *Model, tile_id: TileId, track: ObjectId, text: []const u8) Error!void {
        if (text.len > 0) return m.writeSlot(tile_id, track, text);
        const t = m.tile(tile_id);
        for (t.flows.items, 0..) |f, i| if (f.track == track) {
            _ = t.flows.orderedRemove(i);
            return;
        };
    }

    fn writeSlot(m: *Model, tile_id: TileId, track: ObjectId, text: []const u8) Error!void {
        const tt = m.tileTrackOf(tile_id, track) orelse return error.NoSuchTrack;
        const f = m.tileFlow(tile_id, track) orelse blk: {
            const t = m.tile(tile_id);
            try t.flows.append(m.a(), .{ .track = track });
            break :blk &t.flows.items[t.flows.items.len - 1];
        };
        try m.setItemsText(&f.items, tt.style, text);
    }

    // Process profiles ---------------------------------------------------

    pub fn processIndex(m: *const Model, id: ObjectId) ?usize {
        if (id == .none) return null;
        for (m.processes.items, 0..) |p, i| if (p.id == id) return i;
        return null;
    }

    /// The profile panel `panel` is made with, if it has one.
    pub fn processOf(m: *const Model, panel: usize) ?*const process.Profile {
        const i = m.processIndex(m.panels.items[panel].fab.process) orelse return null;
        return &m.processes.items[i].profile;
    }

    fn dupeProfile(m: *Model, p: process.Profile) Allocator.Error!process.Profile {
        var c = p;
        c.name = try m.a().dupe(u8, p.name);
        return c;
    }

    /// Adds a process profile (a copy); returns its ID.
    pub fn addProcess(m: *Model, p: process.Profile) Error!ObjectId {
        if (!p.valid() or p.name.len == 0) return error.BadValue;
        const id = m.newId();
        try m.processes.append(m.a(), .{ .id = id, .profile = try m.dupeProfile(p) });
        m.revision += 1;
        return id;
    }

    /// Changes process profile `id` to `p` (every panel made with it
    /// follows).
    pub fn setProcess(m: *Model, id: ObjectId, p: process.Profile) Error!void {
        const i = m.processIndex(id) orelse return error.NoSuchObject;
        if (!p.valid() or p.name.len == 0) return error.BadValue;
        m.processes.items[i].profile = try m.dupeProfile(p);
        m.revision += 1;
    }

    /// Removes process profile `id`; refused while a panel is made with it
    /// or a plan's operation uses it.
    pub fn removeProcess(m: *Model, id: ObjectId) Error!void {
        const i = m.processIndex(id) orelse return error.NoSuchObject;
        for (m.panels.items) |p| if (p.fab.process == id) return error.ProcessInUse;
        for (m.plans.items) |pl| for (pl.operations) |op| if (op.process == id) return error.ProcessInUse;
        _ = m.processes.orderedRemove(i);
        m.revision += 1;
    }

    /// Makes panel `panel` with process profile `id` (none: no process).
    pub fn setPanelProcess(m: *Model, panel: usize, id: ObjectId) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        if (id != .none and m.processIndex(id) == null) return error.NoSuchObject;
        m.panels.items[panel].fab.process = id;
        m.revision += 1;
    }

    // Materials and manufacturing plans ---------------------------------

    pub fn profileById(m: *const Model, id: ObjectId) ?*const process.Profile {
        const i = m.processIndex(id) orelse return null;
        return &m.processes.items[i].profile;
    }

    pub fn materialIndex(m: *const Model, id: ObjectId) ?usize {
        if (id == .none) return null;
        for (m.materials.items, 0..) |x, i| if (x.id == id) return i;
        return null;
    }

    pub fn planIndex(m: *const Model, id: ObjectId) ?usize {
        if (id == .none) return null;
        for (m.plans.items, 0..) |x, i| if (x.id == id) return i;
        return null;
    }

    /// The most curves may stray when output is made of them: the active
    /// plan's tolerance, else the library default (0.05 mm).
    pub fn exportTolerance(m: *const Model) f64 {
        return if (m.activePlan()) |p| p.tolerance else @import("graven_format_threemf").default_tolerance;
    }

    /// The plan exported, if any.
    pub fn activePlan(m: *const Model) ?*const manufacture.Plan {
        const i = m.planIndex(m.active_plan) orelse return null;
        return m.plans.items[i];
    }

    /// Takes `v` as a new item of list `fname` (a kind of space): its own
    /// object made for it, the list pointing into the object's part.
    pub fn adopt(m: *Model, comptime fname: []const u8, v: AdoptItem(fname)) Allocator.Error!*AdoptItem(fname) {
        const k = comptime adoptKind(fname);
        const obj = try space_list_.makeWith(k, m.a(), v);
        const p = space_list_.dataOf(k, obj);
        try @field(m, fname).append(m.a(), p);
        return p;
    }

    /// The same, placed at `i` in its list.
    pub fn adoptAt(m: *Model, comptime fname: []const u8, i: usize, v: AdoptItem(fname)) Allocator.Error!*AdoptItem(fname) {
        const k = comptime adoptKind(fname);
        const obj = try space_list_.makeWith(k, m.a(), v);
        const p = space_list_.dataOf(k, obj);
        try @field(m, fname).insert(m.a(), i, p);
        return p;
    }

    /// The kind of space the items of list `fname` are.
    pub fn adoptKind(comptime fname: []const u8) space_list_.Kind {
        const map = .{ .{ "spaces", .canvas }, .{ "sketches", .sketch }, .{ "sheets", .sheet }, .{ "flows", .flow }, .{ "plans", .plan } };
        inline for (map) |e| if (comptime std.mem.eql(u8, e[0], fname)) return e[1];
        @compileError(fname ++ " is not a list of spaces");
    }

    pub fn AdoptItem(comptime fname: []const u8) type {
        return space_list_.Data(adoptKind(fname));
    }

    /// Whether model list `fname` holds pointers into space objects.
    pub fn adopted(comptime fname: []const u8) bool {
        const I = @typeInfo(@FieldType(@FieldType(Model, fname), "items")).pointer.child;
        return @typeInfo(I) == .pointer;
    }

    /// `plans` from the space list's plan objects (after reading a file).
    pub fn sheetsFromSpaces(m: *Model) Allocator.Error!void {
        m.sheets.clearRetainingCapacity();
        for (m.space_list.items.items) |h| if (space_list_.kindOf(h) == .sheet) try m.sheets.append(m.a(), space_list_.dataOf(.sheet, h));
    }

    pub fn plansFromSpaces(m: *Model) Allocator.Error!void {
        m.plans.clearRetainingCapacity();
        for (m.space_list.items.items) |h| if (space_list_.kindOf(h) == .plan) try m.plans.append(m.a(), space_list_.planOf(h));
    }

    fn dupeFinish(m: *Model, f: manufacture.Finish) Allocator.Error!manufacture.Finish {
        return .{ .name = try m.a().dupe(u8, f.name), .color = f.color };
    }

    fn dupeMaterial(m: *Model, x: manufacture.Material) Allocator.Error!manufacture.Material {
        var c = x;
        c.name = try m.a().dupe(u8, x.name);
        const fs = try m.a().alloc(manufacture.Finish, x.finishes.len);
        for (x.finishes, fs) |f, *d| d.* = try m.dupeFinish(f);
        c.finishes = fs;
        if (x.core) |f| c.core = try m.dupeFinish(f);
        c.thicknesses = try m.a().dupe(f64, x.thicknesses);
        return c;
    }

    fn dupePlan(m: *Model, x: manufacture.Plan) Allocator.Error!manufacture.Plan {
        var c = x;
        c.name = try m.a().dupe(u8, x.name);
        c.parts = try m.a().dupe(manufacture.Part, x.parts);
        const ops = try m.a().alloc(manufacture.Operation, x.operations.len);
        for (x.operations, ops) |op, *d| {
            d.* = op;
            d.name = try m.a().dupe(u8, op.name);
            const ts = try m.a().alloc(manufacture.Target, op.targets.len);
            for (op.targets, ts) |t, *dt| {
                dt.* = t;
                dt.layer = try m.a().dupe(u8, t.layer);
                if (t.colour) |f| dt.colour = try m.dupeFinish(f);
            }
            d.targets = ts;
            if (op.impose) |imp| {
                var di = imp;
                di.sheets = try m.a().dupe(ObjectId, imp.sheets);
                di.panels = try m.a().dupe(ObjectId, imp.panels);
                di.media.name = try m.a().dupe(u8, imp.media.name);
                d.impose = di;
            }
            if (op.bed) |bl| {
                var db = bl;
                db.sheets = try m.a().dupe(ObjectId, bl.sheets);
                d.bed = db;
            }
        }
        c.operations = ops;
        return c;
    }

    /// Adds a material (a copy); returns its ID.
    pub fn addMaterial(m: *Model, x: manufacture.Material) Error!ObjectId {
        if (!x.valid()) return error.BadValue;
        const id = m.newId();
        try m.materials.append(m.a(), .{ .id = id, .material = try m.dupeMaterial(x) });
        m.revision += 1;
        return id;
    }

    pub fn setMaterial(m: *Model, id: ObjectId, x: manufacture.Material) Error!void {
        const i = m.materialIndex(id) orelse return error.NoSuchObject;
        if (!x.valid()) return error.BadValue;
        m.materials.items[i].material = try m.dupeMaterial(x);
        m.revision += 1;
    }

    /// Removes material `id`; refused while a plan's part is made of it.
    pub fn removeMaterial(m: *Model, id: ObjectId) Error!void {
        const i = m.materialIndex(id) orelse return error.NoSuchObject;
        for (m.plans.items) |pl| for (pl.parts) |pt| if (pt.material == id) return error.MaterialInUse;
        _ = m.materials.orderedRemove(i);
        m.revision += 1;
    }

    /// Adds a plan (a copy), active when it is the first; returns its ID.
    /// What it names need not exist: `manufacture.warnings` says so.
    pub fn addPlan(m: *Model, x: manufacture.Plan) Error!ObjectId {
        if (x.name.len == 0 or !(x.tolerance > 0 and x.tolerance <= 1)) return error.BadValue;
        for (x.operations) |op| if (op.passes == 0) return error.BadValue;
        const id = m.newId();
        var c = try m.dupePlan(x);
        c.id = id;
        const obj = try space_list_.makePlan(m.a(), c);
        try m.plans.append(m.a(), space_list_.planOf(obj));
        if (m.active_plan == .none) m.active_plan = id;
        m.revision += 1;
        return id;
    }

    /// Replaces plan `id` with `x` (its parts, operations, name).
    pub fn setPlan(m: *Model, id: ObjectId, x: manufacture.Plan) Error!void {
        const i = m.planIndex(id) orelse return error.NoSuchObject;
        if (x.name.len == 0 or !(x.tolerance > 0 and x.tolerance <= 1)) return error.BadValue;
        for (x.operations) |op| if (op.passes == 0) return error.BadValue;
        var c = try m.dupePlan(x);
        c.id = id;
        m.plans.items[i].* = c;
        m.revision += 1;
    }

    /// Removes plan `id`; the next one, if any, becomes active if it was.
    pub fn removePlan(m: *Model, id: ObjectId) Error!void {
        const i = m.planIndex(id) orelse return error.NoSuchObject;
        _ = m.plans.orderedRemove(i);
        if (m.active_plan == id) m.active_plan = if (m.plans.items.len > 0) m.plans.items[0].id else .none;
        m.revision += 1;
    }

    pub fn setActivePlan(m: *Model, id: ObjectId) Error!void {
        if (id != .none and m.planIndex(id) == null) return error.NoSuchObject;
        m.active_plan = id;
        m.revision += 1;
    }

    /// The colour the active plan gives stackup layer `layer` of panel
    /// `panel`, if it gives one: the last operation's that does.
    pub fn planColour(m: *const Model, panel: usize, layer: []const u8) ?manufacture.Finish {
        const pl = m.activePlan() orelse return null;
        return pl.makes(m.panels.items[panel].id, layer, null).colour;
    }

    // Legend sheets ------------------------------------------------------

    pub fn sheetIndex(m: *const Model, id: ObjectId) ?usize {
        if (id == .none) return null;
        for (m.sheets.items, 0..) |sh, i| if (sh.id == id) return i;
        return null;
    }

    /// Sheet `id`, read only.
    pub fn sheetToRead(m: *const Model, id: ObjectId) ?*const LegendSheet {
        const i = m.sheetIndex(id) orelse return null;
        return m.sheets.items[i];
    }

    pub fn sheetById(m: *Model, id: ObjectId) Error!*LegendSheet {
        return m.sheets.items[m.sheetIndex(id) orelse return error.NoSuchObject];
    }

    /// Whether `id` names a grid, a track or a panel: something a sheet's
    /// scope may be.
    fn isScope(m: *const Model, id: ObjectId) bool {
        if (id == .none) return false;
        for (m.panels.items) |p| {
            if (p.id == id) return true;
            for (p.grids.items) |g| if (g.id == id) return true;
            for (p.regions.items) |r| if (r.id == id) return true;
        }
        return false;
    }

    /// The keys in scope `scope` (a grid's, in rows, then columns; a
    /// track's, in its flow's order; a panel's grids' and tracks'), into
    /// `out`.
    pub fn scopeTiles(m: *const Model, al: Allocator, scope: ObjectId, out: *std.ArrayList(TileId)) Allocator.Error!void {
        for (0..m.parentCount()) |k| {
            const pi = m.parentAt(k);
            const whole = m.parentId(pi) == scope;
            for (m.gridsIn(pi)) |g| if (whole or g.id == scope) try gridTiles(m, al, g, out);
            for (m.regionsIn(pi), 0..) |r, ri| if (whole or r.id == scope) {
                for (m.ownItems(pi, ri)) |item| if (item.tileOf()) |t| if (!m.tileConst(t).removed) try out.append(al, t);
            };
        }
    }

    fn gridTiles(m: *const Model, al: Allocator, g: Grid, out: *std.ArrayList(TileId)) Allocator.Error!void {
        const start = out.items.len;
        for (g.instances.items) |inst| if (m.tileIndex(inst.tile) != null and !m.tileConst(inst.tile).removed) try out.append(al, inst.tile);
        // In rows, then columns.
        const Ctx = struct {
            g: Grid,
            fn at(c: @This(), t: TileId) [2]u32 {
                for (c.g.instances.items) |inst| if (inst.tile == t) return .{ inst.row, inst.col };
                return .{ 0, 0 };
            }
            fn lt(c: @This(), a_: TileId, b_: TileId) bool {
                const x = c.at(a_);
                const y = c.at(b_);
                return x[0] < y[0] or (x[0] == y[0] and x[1] < y[1]);
            }
        };
        std.mem.sort(TileId, out.items[start..], Ctx{ .g = g }, Ctx.lt);
    }

    /// Tile `t` and the tiles at its grid place in grids linked with its
    /// grid (sharing a shape: a key and the legend printed beside it on
    /// the plate), into `out`. Holes are left out: they show no text.
    pub fn companions(m: *const Model, al: Allocator, t: TileId, out: *std.ArrayList(TileId)) Allocator.Error!void {
        try out.append(al, t);
        const at = m.gridInstanceOf(t) orelse return;
        const g = m.gridsIn(at.parent)[at.grid];
        const inst = g.instances.items[at.index];
        const root = if (g.link != .none) g.link else g.id;
        for (0..m.parentCount()) |pk| for (m.gridsIn(m.parentAt(pk))) |h| {
            if (h.id == g.id) continue;
            const hroot = if (h.link != .none) h.link else h.id;
            if (hroot != root) continue;
            for (h.instances.items) |hi| if (hi.col == inst.col and hi.row == inst.row and m.tileIndex(hi.tile) != null and !m.tileConst(hi.tile).removed) {
                const hole = for (h.stamps.items) |st| {
                    if (st.id == hi.stamp) break st.role == .hole;
                } else false;
                if (!hole) try out.append(al, hi.tile);
            };
        };
    }

    /// The key named `name` among those in scope `scope`.
    pub fn keyInScope(m: *const Model, al: Allocator, scope: ObjectId, name: []const u8) Allocator.Error!?TileId {
        var keys: std.ArrayList(TileId) = .empty;
        defer keys.deinit(al);
        try m.scopeTiles(al, scope, &keys);
        for (keys.items) |t| if (std.mem.eql(u8, m.tileConst(t).designator, name)) return t;
        return null;
    }

    /// The cell that drives slot `slot` of tile `t`, if a sheet's does: the
    /// first sheet's whose row's key is `t`, or has `t` beside it, with a
    /// column of that name.
    pub fn sheetCellOf(m: *const Model, t: TileId, slot: []const u8) ?struct { sheet: usize, row: usize, col: usize } {
        const al = m.arena.child_allocator;
        var near: std.ArrayList(TileId) = .empty;
        defer near.deinit(al);
        for (m.sheets.items, 0..) |sh, si| {
            if (sh.texts or sh.data) continue;
            const col = for (0..sh.columnCount()) |k| { const c = sh.titleCell(k);
                if (LegendSheet.titleIs(c.text(), slot)) break k;
            } else continue;
            if (sh.build != null) {
                // A piece it made: its row's cell.
                const made = m.tileConst(t).made orelse continue;
                if (made.sheet != sh.id) continue;
                for (sh.dataRows(), 0..) |row, ri| if (row.id == made.row) {
                    if (col >= sh.columnCount()) return null;
                    return .{ .sheet = si, .row = ri, .col = col };
                };
                continue;
            }
            for (0..sh.dataRows().len) |ri| {
                const key = (m.sheetRowLink(al, sh, ri) catch return null) orelse continue;
                if (m.tileIndex(key) == null) continue;
                near.clearRetainingCapacity();
                m.companions(al, key, &near) catch return null;
                if (std.mem.indexOfScalar(TileId, near.items, t) != null) return .{ .sheet = si, .row = ri, .col = col };
            }
        }
        return null;
    }

    fn itemsEql(x_items: []const Item, y_items: []const Item) bool {
        if (x_items.len != y_items.len) return false;
        for (x_items, y_items) |x, y| if (!std.meta.eql(x, y)) return false;
        return true;
    }

    /// The track (anywhere) whose ID is `id`.
    fn regionWithId(m: *Model, id: ObjectId) ?*TileRegion {
        for (0..m.parentCount()) |k| for (m.regionsIn(m.parentAt(k))) |*r| if (r.id == id) return r;
        return null;
    }

    /// The track whose ID is `id`, by its parent and index.
    pub fn trackWithId(m: *const Model, id: ObjectId) ?TrackRef {
        if (id == .none) return null;
        for (0..m.parentCount()) |k| {
            const pi = m.parentAt(k);
            for (m.regionsIn(pi), 0..) |r, ri| if (r.id == id) return .{ .parent = pi, .region = ri };
        }
        return null;
    }

    /// The caption whose ID is `id`.
    fn captionWithId(m: *Model, id: ObjectId) ?*SketchCaption {
        if (id == .none) return null;
        for (m.sketches.items) |it| for (it.captions.items) |*sc| if (sc.id == id) return sc;
        return null;
    }

    // Name links ---------------------------------------------------------
    //
    // A reference by name (a sheet's row to its key, caption or track) is
    // looked up by the name once, when the link is made, and held by the
    // object's ID from then on (the owner, 2026-11-26): renaming the
    // object or the reference renames both. These are the shared pieces.

    /// The name of linkable object `id` (a key, a caption or a track),
    /// or null when there is none (removed, or never was).
    pub fn linkedName(m: *const Model, id: ObjectId) ?[]const u8 {
        if (id == .none) return null;
        if (m.tileIndex(id)) |i| return if (m.tiles.items[i].removed) null else m.tiles.items[i].designator;
        for (m.sketches.items) |it| for (it.captions.items) |sc| if (sc.id == id) return sc.name;
        if (m.trackWithId(id)) |t| return m.nameOf(m.regionsIn(t.parent)[t.region]);
        return null;
    }

    /// Renames linkable object `id` (a key, a caption or a track).
    pub fn renameLinked(m: *Model, id: ObjectId, name: []const u8) Error!void {
        if (m.tileIndex(id) != null) return m.renameTile(id, name);
        if (m.captionWithId(id) != null) return m.renameCaption(id, name);
        if (m.trackWithId(id)) |t| return m.renameRegion(t.parent, t.region, name);
        return error.NoSuchObject;
    }

    /// Renames caption `id`, and its tracks with it (its base and its
    /// uses' copies): they are the caption.
    pub fn renameCaption(m: *Model, id: ObjectId, name: []const u8) Error!void {
        if (name.len == 0) return error.BadValue;
        const sc = m.captionWithId(id) orelse return error.NoSuchObject;
        const owned = try m.a().dupe(u8, name);
        sc.name = owned;
        for (0..m.parentCount()) |k| for (m.regionsIn(m.parentAt(k))) |*r| {
            if (r.caption == id) try m.setName(r.id, owned);
        };
        m.revision += 1;
    }

    /// The object a sheet's row names, looked up by `name`: a key in its
    /// scope; for a text sheet, a caption, else a track, of that name.
    fn sheetLookup(m: *const Model, al: Allocator, sh: *const LegendSheet, name: []const u8) Allocator.Error!?ObjectId {
        if (sh.data or sh.build != null) return null;
        if (!sh.texts) return m.keyInScope(al, sh.scope, name);
        for (m.sketches.items) |it| for (it.captions.items) |sc| if (std.mem.eql(u8, sc.name, name)) return sc.id;
        for (0..m.parentCount()) |k| for (m.regionsIn(m.parentAt(k))) |r| {
            if (r.caption == .none and std.mem.eql(u8, m.nameOf(r), name)) return r.id;
        };
        return null;
    }

    /// What row `row` of sheet `sh` is linked to: its held ID while that
    /// object is there, else what its name finds (the link being made).
    pub fn sheetRowLink(m: *const Model, al: Allocator, sh: *const LegendSheet, ri: usize) Allocator.Error!?ObjectId {
        const row = &sh.dataRows()[ri];
        if (sh.build != null) {
            // A build sheet's row: the first piece it made.
            for (m.tiles.items) |t| if (!t.removed) if (t.made) |made| if (made.sheet == sh.id and made.row == row.id and made.copy == 0) return t.id;
            return null;
        }
        if (m.linkedName(row.target) != null) return row.target;
        return m.sheetLookup(al, sh, sh.key(ri));
    }

    /// Makes and keeps every sheet row's link: a row not yet linked (or
    /// whose object is gone) is linked by its name; a linked row takes
    /// its object's name, renamed since. Run first in `syncSheets`.
    fn linkSheetRows(m: *Model) Error!void {
        const al = m.arena.child_allocator;
        for (m.sheets.items) |sh| for (sh.dataRows(), 0..) |*row, ri| {
            if (sh.build != null) continue;
            if (m.linkedName(row.target)) |name| {
                if (!std.mem.eql(u8, name, sh.key(ri))) {
                    try sh.setKey(m.a(), ri, try m.a().dupe(u8, name));
                    m.revision += 1;
                }
                continue;
            }
            if (try m.sheetLookup(al, sh, sh.key(ri))) |id| if (id != row.target) {
                row.target = id;
                m.revision += 1;
            };
        };
    }

    /// Shows every sketch's captions in its sketch panels: in each, a
    /// track for each caption (made the first time), held at its leader's
    /// end as the sketch stands, its text the caption's base track's.
    /// Run after every action, with `syncSheets`.
    pub fn syncCaptions(m: *Model) Error!void {
        for (m.panels.items, 0..) |*p, pi| {
            if (p.sketch == .none) continue;
            const si = m.sketchIndex(p.sketch) orelse continue;
            const item = m.sketches.items[si];
            if (item.captions.items.len == 0) continue;
            const sk = item.used();
            const parent: Parent = .{ .panel = pi };
            for (item.captions.items) |sc| {
                const e = sk.point(sc.end) catch continue;
                const at: geom.Point = .{ .x = p.sketch_at.x - m.posOf(p).x + e.x, .y = p.sketch_at.y - m.posOf(p).y + e.y };
                const origin: geom.Point = .{ .x = if (sc.right) at.x else at.x - sc.length, .y = at.y + sc.pitch / 2 };
                const ri = for (m.regionsIn(parent), 0..) |r, k| {
                    if (r.caption == sc.id) break k;
                } else blk: {
                    if (m.styleIndex(sc.style) == null) continue;
                    var name_buf: [32]u8 = undefined;
                    const name = m.freshName(&name_buf, m.containerOf(parent), "Caption");
                    const k = try m.addTracks(parent, .{ .name = name, .origin = origin, .kind = .track, .style = sc.style, .count = 1, .length = sc.length / sc.pitch, .pitch = sc.pitch });
                    const r = &m.regionsIn(parent)[k];
                    r.caption = sc.id;
                    r.alignment = if (sc.right) .start else .end;
                    break :blk k;
                };
                const r = &m.regionsIn(parent)[ri];
                if (m.posOf(r).x != origin.x or m.posOf(r).y != origin.y) try m.setPlace(r.id, origin);
                // Its text: the base track's (text and breaks; no tiles),
                // unless edited here, which makes it its own; emptied, it
                // follows the base again.
                const fi = m.flowIndex(m.regionsIn(parent)[ri].flow) orelse continue;
                const f = m.flows.items[fi];
                if (r.caption_own) {
                    if (f.items.items.len > 0) continue;
                    r.caption_own = false;
                    r.caption_copy = &.{};
                }
                if (!itemsEql(f.items.items, r.caption_copy)) {
                    r.caption_own = true;
                    m.revision += 1;
                    continue;
                }
                const base = m.regionWithId(sc.base) orelse continue;
                const bfi = m.flowIndex(base.flow) orelse continue;
                if (bfi == fi) continue;
                const bf = m.flows.items[bfi];
                f.style = bf.style;
                f.paragraph_default = bf.paragraph_default;
                f.leading = bf.leading;
                f.paragraph = bf.paragraph;
                var text: std.ArrayList(Item) = .empty;
                for (bf.items.items) |it| if (it.what != .tile) try text.append(m.a(), it);
                if (itemsEql(f.items.items, text.items)) continue;
                f.items.clearRetainingCapacity();
                try f.items.appendSlice(m.a(), text.items);
                m.regionsIn(parent)[ri].caption_copy = text.items;
                m.revision += 1;
            }
        }
    }

    /// Sets dial `object` of sketch `index`'s labels: from column `col`
    /// of sheet `sheet` (`.none`: no labels), in `style` at line pitch
    /// `pitch`, each label's track `length` long (mm). Returns its ID.
    pub fn setDialLabels(m: *Model, index: usize, object: u32, sheet: ObjectId, col: usize, style: StyleId, pitch: f64, length: f64) Error!ObjectId {
        if (index >= m.sketches.items.len) return error.NoSuchItem;
        if (!(pitch > 0) or !(length > 0)) return error.BadSize;
        if (m.styleIndex(style) == null) return error.NoSuchStyle;
        const item = m.sketches.items[index];
        if (sketch_.composite.macroGeometry(&item.sketch, object) == null) return error.NoSuchItem;
        var column: []const u8 = "";
        if (sheet != .none) {
            const sh = m.sheetToRead(sheet) orelse return error.NoSuchItem;
            if (col >= sh.columnCount()) return error.NoSuchItem;
            column = try m.a().dupe(u8, sh.title(col));
        }
        const d = m.dialOf(index, object) orelse blk: {
            try item.dials.append(m.a(), .{ .id = m.newId(), .object = object, .style = style, .pitch = pitch, .length = length });
            break :blk &item.dials.items[item.dials.items.len - 1];
        };
        d.sheet = sheet;
        d.col = col;
        d.column = column;
        d.style = style;
        d.pitch = pitch;
        d.length = length;
        m.revision += 1;
        try m.syncDials();
        return d.id;
    }

    /// Sets how dial `object` of sketch `index`'s labels stand: upright,
    /// or along its tangent turned on by `offset` degrees.
    pub fn setDialOrientation(m: *Model, index: usize, object: u32, upright: bool, offset: f64) Error!void {
        if (!std.math.isFinite(offset)) return error.BadSize;
        const d = m.dialOf(index, object) orelse return error.NoSuchItem;
        d.upright = upright;
        d.offset = offset;
        m.revision += 1;
        try m.syncDials();
    }

    /// Dial `object` of sketch `index`'s labels, if it has any set.
    pub fn dialOf(m: *Model, index: usize, object: u32) ?*SketchDial {
        if (index >= m.sketches.items.len) return null;
        for (m.sketches.items[index].dials.items) |*d| if (d.object == object) return d;
        return null;
    }

    /// Where a dial's label `k` goes and how it turns, in its sketch's
    /// frame: the centre of its track, and the turn (degrees). Null when
    /// the dial has no such label.
    pub fn dialLabelAt(sk: *const sketch_.Sketch, d: SketchDial, k: u32) ?struct { at: geom.Point, turn: f64 } {
        const mg = sketch_.composite.macroGeometry(sk, d.object) orelse return null;
        const pg = switch (sk.geometry.items[mg].kind) {
            .polar_grid => |x| x,
            else => return null,
        };
        const dl = pg.dial orelse return null;
        if (k >= dialLabelCount(sk, d)) return null;
        const i = k * (dl.per + 1);
        const at = sk.point(.{ .geom = mg, .role = .node, .i = i, .j = 3 }) catch return null;
        const theta = std.math.radiansToDegrees(pg.angle(sk.vars.items, i));
        return .{ .at = at, .turn = if (d.upright) 0 else theta - 90 + d.offset };
    }

    /// How many labels a dial has: one at each large tick (the last is
    /// the first when it goes all the way round).
    pub fn dialLabelCount(sk: *const sketch_.Sketch, d: SketchDial) u32 {
        const mg = sketch_.composite.macroGeometry(sk, d.object) orelse return 0;
        const pg = switch (sk.geometry.items[mg].kind) {
            .polar_grid => |x| x,
            else => return 0,
        };
        if (pg.dial == null) return 0;
        const n = pg.largeCount();
        return if (pg.full(sk.vars.items)) n else n + 1;
    }

    /// Writes every dial's labels into each use of its sketch: a track a
    /// label, at its bind point on the labels' ring, turned as the dial
    /// says, its text the sheet column's cell (row k for label k; an edit
    /// made in the track goes into that cell, as a text sheet's do). A
    /// sketch view on a workspace shows the sketch as it is being edited;
    /// a sketch panel, as last accepted. Labels a dial no longer has (a
    /// count lowered, its sheet unset, the dial gone) are removed.
    pub fn syncDials(m: *Model) Error!void {
        const al = m.arena.child_allocator;
        const Use = struct { parent: Parent, off: geom.Point, sk: *const sketch_.Sketch, item: usize };
        var uses: std.ArrayList(Use) = .empty;
        defer uses.deinit(al);
        for (m.sketches.items, 0..) |item, ii| {
            if (item.dials.items.len == 0) continue;
            // Its own space, where it is defined and edited, at its origin.
            if (m.homeOf(item.id)) |hs| try uses.append(al, .{ .parent = .{ .space = hs }, .off = .{ .x = 0, .y = 0 }, .sk = &item.sketch, .item = ii });
            for (m.spaces.items, 0..) |sp, si| for (sp.sketch_views.items) |v| {
                if (v.sketch == item.id) try uses.append(al, .{ .parent = .{ .space = si }, .off = m.posOf(v), .sk = &item.sketch, .item = ii });
            };
            for (m.panels.items, 0..) |p, pi| {
                if (p.sketch == item.id) try uses.append(al, .{ .parent = .{ .panel = pi }, .off = .{ .x = p.sketch_at.x - m.posOf(p).x, .y = p.sketch_at.y - m.posOf(p).y }, .sk = item.used(), .item = ii });
            }
        }
        // Labels no longer wanted, in every parent.
        for (0..m.parentCount()) |pk| {
            const parent = m.parentAt(pk);
            var ri: usize = m.regionsIn(parent).len;
            while (ri > 0) {
                ri -= 1;
                const r = m.regionsIn(parent)[ri];
                if (r.dial == .none) continue;
                const keep = for (uses.items) |u| {
                    if (!u.parent.eql(parent)) continue;
                    const d = for (m.sketches.items[u.item].dials.items) |x| {
                        if (x.id == r.dial) break x;
                    } else continue;
                    break m.dialHasLabels(m.sketches.items[u.item].id, d) and r.dial_tick < dialLabelCount(u.sk, d);
                } else false;
                if (!keep) try m.removeRegion(parent, ri);
            }
        }
        for (uses.items) |u| {
            for (m.sketches.items[u.item].dials.items) |d| {
                // Its labels from an expression of their number, or a
                // sheet's column (a workbook's is read only from here).
                const by_expr = m.bindingOf(.{ .dial = .{ .sketch = m.sketches.items[u.item].id, .object = d.object } });
                const own: ?*LegendSheet = for (m.sheets.items) |x| {
                    if (x.id == d.sheet) break x;
                } else null;
                const sh: ?*const LegendSheet = if (own) |o| o else m.sheetToRead(d.sheet);
                if (sh == null and by_expr == null) continue;
                // Its column found again by name should it have moved.
                var col = d.col;
                if (sh) |s_| if (col >= s_.columnCount() or !LegendSheet.titleIs(s_.title(col), d.column)) {
                    for (0..s_.columnCount()) |ci| if (LegendSheet.titleIs(s_.title(ci), d.column)) {
                        col = ci;
                    };
                };
                const n = dialLabelCount(u.sk, d);
                for (0..n) |kk| {
                    const k: u32 = @intCast(kk);
                    const spot = dialLabelAt(u.sk, d, k) orelse continue;
                    const c: geom.Point = .{ .x = u.off.x + spot.at.x, .y = u.off.y + spot.at.y };
                    const t = std.math.degreesToRadians(spot.turn);
                    // Its origin, so that its band's centre, turned about
                    // it, is on the label's place.
                    const hx = d.length / 2;
                    const hy = -d.pitch / 2;
                    const origin: geom.Point = .{ .x = c.x - (@cos(t) * hx - @sin(t) * hy), .y = c.y - (@sin(t) * hx + @cos(t) * hy) };
                    const ri = for (m.regionsIn(u.parent), 0..) |r, x| {
                        if (r.dial == d.id and r.dial_tick == k) break x;
                    } else blk: {
                        if (m.styleIndex(d.style) == null) break;
                        var name_buf: [32]u8 = undefined;
                        const name = m.freshName(&name_buf, m.containerOf(u.parent), "Label");
                        const x = try m.addTracks(u.parent, .{ .name = name, .origin = origin, .kind = .track, .style = d.style, .count = 1, .length = d.length / d.pitch, .pitch = d.pitch });
                        const r = &m.regionsIn(u.parent)[x];
                        r.dial = d.id;
                        r.dial_tick = k;
                        r.alignment = .centre;
                        break :blk x;
                    };
                    const r = &m.regionsIn(u.parent)[ri];
                    if (m.posOf(r).x != origin.x or m.posOf(r).y != origin.y or r.turn != spot.turn) {
                        try m.setPlace(r.id, origin);
                        r.turn = spot.turn;
                        m.revision += 1;
                    }
                    const fi = m.flowIndex(r.flow) orelse continue;
                    const f = m.flows.items[fi];
                    const now = try itemsText(al, f.items.items);
                    defer al.free(now);
                    if (by_expr) |bk| {
                        const text = try m.boundText(al, bk, k + 1) orelse continue;
                        defer al.free(text);
                        if (!std.mem.eql(u8, now, text)) {
                            try m.setItemsText(&f.items, d.style, text);
                            m.revision += 1;
                        }
                        continue;
                    }
                    const shc = sh.?;
                    // Its text: the cell (an edit in the track into it).
                    if (k >= shc.dataRows().len or col >= shc.columnCount()) continue;
                    if (own) |o| if (r.sheet_copy) |last| if (!std.mem.eql(u8, now, last)) {
                        try o.setDataCell(m.a(), k, col, try m.a().dupe(u8, now));
                    };
                    const text = shc.dataCell(k, col);
                    if (!std.mem.eql(u8, now, text)) {
                        try m.setItemsText(&f.items, d.style, text);
                        m.revision += 1;
                    }
                    if (r.sheet_copy == null or !std.mem.eql(u8, r.sheet_copy.?, text)) r.sheet_copy = try m.a().dupe(u8, text);
                }
            }
        }
    }

    /// Whether track `r` is a use's copy of a caption (which follows its
    /// base, not a sheet).
    fn isCaptionCopy(m: *const Model, r: *const TileRegion) bool {
        if (r.caption == .none) return false;
        for (m.sketches.items) |it| for (it.captions.items) |sc| {
            if (sc.id == r.caption) return sc.base != r.id;
        };
        return false;
    }

    /// Writes each text sheet's cells into its text holders: for each
    /// row, the track it is linked to (a caption's base, for a caption)
    /// gets the cell of the column shown, or the default when that
    /// is empty. A holder edited since (its text not what was last
    /// written) puts its text into that cell first: the sheet and the
    /// text holders are one text, edited in either.
    pub fn syncTextSheets(m: *Model) Error!void {
        const al = m.arena.child_allocator;
        for (m.sheets.items) |sh| {
            if (!sh.texts) continue;
            for (sh.dataRows(), 0..) |*row, ri| {
                // Its holder, by the ID it is linked to: a caption's base
                // (its uses follow it), or a track.
                const link = row.target;
                if (m.linkedName(link) == null) continue;
                for (0..m.parentCount()) |k| {
                    const pi = m.parentAt(k);
                    for (m.regionsIn(pi)) |*r| {
                        if (!(r.id == link or (r.caption == link and !m.isCaptionCopy(r)))) continue;
                        // A dial's label is its dial's sheet column's.
                        if (r.dial != .none) continue;
                        const fi = m.flowIndex(r.flow) orelse continue;
                        const f = m.flows.items[fi];
                        const now = try itemsText(al, f.items.items);
                        defer al.free(now);
                        const col = @min(sh.shown, sh.columnCount() -| 1);
                        if (r.sheet_copy) |last| if (!std.mem.eql(u8, now, last)) {
                            // Edited in the track: into the cell shown.
                            try sh.setDataCell(m.a(), ri, col, try m.a().dupe(u8, now));
                        };
                        const cell = sh.dataCell(ri, col);
                        const text = if (cell.len == 0) sh.dataCell(ri, 0) else cell;
                        if (!std.mem.eql(u8, now, text)) try m.setItemsText(&f.items, if (r.style) |st| st else f.style, text);
                        if (r.sheet_copy == null or !std.mem.eql(u8, r.sheet_copy.?, text)) r.sheet_copy = try m.a().dupe(u8, text);
                    }
                }
            }
        }
    }

    /// A text sheet named `name`: a row for each caption (by its name),
    /// its default text what the caption's base shows now, and a column
    /// for each of `languages` after the default. Returns its ID.
    pub fn makeTextSheet(m: *Model, name: []const u8, languages: []const []const u8) Error!ObjectId {
        const al = m.arena.child_allocator;
        var sh: LegendSheet = .{ .id = m.newId(), .name = try m.a().dupe(u8, name), .scope = .none, .texts = true };
        try sh.setTitle(m.a(), 0, "Default");
        for (languages, 1..) |l, k| try sh.setTitle(m.a(), k, try m.a().dupe(u8, l));
        for (m.sketches.items) |it| for (it.captions.items) |sc| {
            const base = m.regionWithId(sc.base);
            const text = if (base) |b| if (m.flowIndex(b.flow)) |fi| try itemsText(al, m.flows.items[fi].items.items) else try al.alloc(u8, 0) else try al.alloc(u8, 0);
            defer al.free(text);
            try sh.appendRow(m.a(), .{ .target = sc.id }, &.{ try m.a().dupe(u8, sc.name), try m.a().dupe(u8, text) });
        };
        _ = try m.adopt("sheets", sh);
        m.revision += 1;
        try m.syncSheets();
        return sh.id;
    }

    /// A text sheet named `name` with the rows given, `rows` in pairs (a
    /// row's name, its default text), and a column for each of
    /// `languages` after the default, empty. Rows that name nothing in
    /// the document stand on their own: the interface's labels are such
    /// rows, named by element ids (the GUI's `labels.zig`). Returns its ID.
    pub fn makeRowsSheet(m: *Model, name: []const u8, languages: []const []const u8, rows: []const []const u8) Error!ObjectId {
        var sh: LegendSheet = .{ .id = m.newId(), .name = try m.a().dupe(u8, name), .scope = .none, .texts = true };
        try sh.setTitle(m.a(), 0, "Default");
        for (languages, 1..) |l, k| try sh.setTitle(m.a(), k, try m.a().dupe(u8, l));
        var i: usize = 0;
        while (i + 1 < rows.len) : (i += 2) {
            try sh.appendRow(m.a(), .{}, &.{ try m.a().dupe(u8, rows[i]), try m.a().dupe(u8, rows[i + 1]) });
        }
        _ = try m.adopt("sheets", sh);
        m.revision += 1;
        try m.syncSheets();
        return sh.id;
    }

    /// Which of text sheet `id`'s columns its text holders show (0: the
    /// default).
    pub fn setSheetShown(m: *Model, id: ObjectId, col: usize) Error!void {
        const sh = try m.sheetById(id);
        if (!sh.texts or col >= sh.columnCount()) return error.NoSuchItem;
        sh.shown = col;
        // Its holders bound to its cells (`textsToBindings`): to the
        // column now shown.
        for (m.bindings.items, 0..) |*b, k| {
            if (b.target != .track) continue;
            const bc = m.boundCell(k) orelse continue;
            if (bc.sheet != id or bc.row == 0) continue;
            const ri = bc.row - 1;
            if (ri >= sh.dataRows().len) continue;
            const want = textShownCol(sh, ri);
            if (bc.col == want) continue;
            b.formula = .{ .source = try m.cellFormula(sh.name, bc.row, want) };
            b.applied = null;
        }
        m.revision += 1;
        try m.syncSheets();
    }

    /// Writes every slot a sheet drives from its cell: for each row whose
    /// key is in its sheet's scope, each column's slot on the key and on
    /// the tiles beside it that have one of that name. A slot two sheets
    /// drive takes the first's. Slots no column names keep their own
    /// content. Run after every action (as constraints are solved), so
    /// the keys always show their sheets.
    pub fn syncSheets(m: *Model) Error!void {
        m.syncInherited();
        // Inside a block being committed: once, after its last edit.
        if (m.sheet_hold > 0) return;
        try m.syncSheetsNow();
        m.normalTileFlows();
    }

    /// Every tile's own content in one form, whatever order it was
    /// written in: its flows by track, none empty (no flow and an empty
    /// one read alike). What sheets drive is then a function of the
    /// sheets, so undoing a sheet edit by its inverse gives the model
    /// back exactly.
    pub fn normalTileFlows(m: *Model) void {
        const lessThan = struct {
            fn f(_: void, x: TileFlow, y: TileFlow) bool {
                return @intFromEnum(x.track) < @intFromEnum(y.track);
            }
        }.f;
        for (m.tiles.items) |*t| {
            var k: usize = 0;
            while (k < t.flows.items.len) {
                if (t.flows.items[k].items.items.len == 0) {
                    _ = t.flows.orderedRemove(k);
                } else k += 1;
            }
            std.sort.insertion(TileFlow, t.flows.items, {}, lessThan);
        }
    }

    fn syncSheetsNow(m: *Model) Error!void {
        try m.syncSheetCalc();
        // Text sheets' cells in their text holders (a caption's base
        // among them), then a sketch's captions in its uses: content
        // driven from elsewhere, as a sheet's cells drive slots.
        try m.linkSheetRows();
        try m.syncSheetRefs();
        try m.syncBuildSheets();
        try m.syncParamLinks();
        try m.syncBindings();
        try m.syncSketchCells();
        try m.syncTextSheets();
        try m.syncCaptions();
        try m.syncDials();
        try m.syncGridFills();
        try m.syncPrototypeSketches();
        try m.syncArticles();
        try m.syncFlowPlacements();
        if (m.sheets.items.len == 0 and m.generators.items.len == 0) return m.syncSequenceSlots();
        const al = m.arena.child_allocator;
        var near: std.ArrayList(TileId) = .empty;
        defer near.deinit(al);
        var done: std.AutoHashMapUnmanaged([2]u128, void) = .empty;
        defer done.deinit(al);
        // Build sheets: each row's cells in the pieces it made.
        {
            var srcs: std.ArrayList(BuildSrc) = .empty;
            defer srcs.deinit(al);
            try m.buildSources(al, &srcs);
            for (srcs.items) |src| for (m.tiles.items) |t| {
                if (t.removed) continue;
                const made = t.made orelse continue;
                if (made.sheet != src.id) continue;
                const ri = for (src.sheet.dataRows(), 0..) |_, k| {
                    if (rowKey(src.sheet, k) == made.row) break k;
                } else continue;
                // Each of its tracks (front and back) from its column, or
                // from the row it names (plan 7).
                const back_tracks: []const TileTrack = if (m.backOf(t.id)) |bp| bp.tracks else &.{};
                for ([_][]const TileTrack{ m.prototypeOf(t.id).tracks, back_tracks }) |list| for (list) |tt| {
                    if (tt.sequence != null) continue;
                    const cell = m.srcRowCellNamed(src, ri, tt.name) orelse continue;
                    const now = try m.tileTrackText(al, t.id, tt.id);
                    defer al.free(now);
                    if (!std.mem.eql(u8, now, cell.text)) try m.writeDrivenSlot(t.id, tt.id, cell.text);
                };
            };
        }
        for (m.sheets.items) |sh| {
            if (sh.texts or sh.data or sh.build != null) continue;
            for (sh.dataRows(), 0..) |row, ri| {
                // Its key, by the ID it is linked to.
                const key = row.target;
                if (m.tileIndex(key) == null or m.linkedName(key) == null) continue;
                near.clearRetainingCapacity();
                try m.companions(al, key, &near);
                for (0..sh.columnCount()) |ci| { const col = sh.titleCell(ci);
                    const text = sh.dataCell(ri, ci);
                    for (near.items) |t| {
                        const track = m.tileTrackNamed(t, col.text()) orelse continue;
                        if (m.tileTrackOf(t, track).?.sequence != null) continue;
                        const gop = try done.getOrPut(al, .{ @backingInt(t), @backingInt(track) });
                        if (gop.found_existing) continue;
                        const now = try m.tileTrackText(al, t, track);
                        defer al.free(now);
                        if (!std.mem.eql(u8, now, text)) try m.writeDrivenSlot(t, track, text);
                    }
                }
            }
        }
        try m.syncSequenceSlots();
    }

    // Sequence numbers ---------------------------------------------------

    /// A tile's sequence number (the owner, 2026-12-12): its place, from 1,
    /// in its container, derived from where it is, never stored on the
    /// tile. In a grid, its point's: rows, then columns (a polar grid ring
    /// by ring; a tile spanning points takes its first), so every stamp's
    /// tile on a point, and the tile on the same point of a grid that
    /// follows it, share the number, and an empty point keeps its own;
    /// a grid fill's points have no such order, so its tiles are counted
    /// in order. In tracks: in their content's order, a panel's (or
    /// space's) tracks numbering on through each other in turn (K1 to
    /// K104 over a keyboard's rows), spacers (blanks) taking none.
    pub const TileSequence = struct { container: ObjectId, name: []const u8, n: u32 };

    pub const Numbered = struct { tile: TileId, n: u32 };

    /// Tile `t`'s sequence number, or null where it is in no track or grid.
    pub fn tileSequence(m: *const Model, t: TileId) ?TileSequence {
        const al = m.arena.child_allocator;
        var list: std.ArrayList(Numbered) = .empty;
        defer list.deinit(al);
        for (0..m.parentCount()) |k| {
            const pi = m.parentAt(k);
            for (m.gridsIn(pi)) |g| {
                list.clearRetainingCapacity();
                m.gridNumbers(al, g, &list) catch return null;
                for (list.items) |x| if (x.tile == t) return .{ .container = g.id, .name = m.nameOf(g), .n = x.n };
            }
            list.clearRetainingCapacity();
            m.trackNumbers(al, pi, &list) catch return null;
            for (list.items) |x| if (x.tile == t) return .{ .container = m.parentId(pi), .name = m.parentName(pi), .n = x.n };
        }
        return null;
    }

    /// Grid `g`'s tiles with their numbers, into `out`.
    fn gridNumbers(m: *const Model, al: Allocator, g: Grid, out: *std.ArrayList(Numbered)) Allocator.Error!void {
        if (g.fill) {
            var ids: std.ArrayList(TileId) = .empty;
            defer ids.deinit(al);
            try m.gridTiles(al, g, &ids);
            var n: u32 = 0;
            for (ids.items) |t| if (!m.prototypeOf(t).spacer) {
                n += 1;
                try out.append(al, .{ .tile = t, .n = n });
            };
            return;
        }
        for (g.instances.items) |inst| {
            if (m.tileIndex(inst.tile) == null or m.tileConst(inst.tile).removed or inst.loose != null) continue;
            if (m.prototypeOf(inst.tile).spacer) continue;
            // Holes show no text: numbered, but given none.
            const hole = for (g.stamps.items) |st| {
                if (st.id == inst.stamp) break st.role == .hole;
            } else false;
            if (hole) continue;
            try out.append(al, .{ .tile = inst.tile, .n = inst.row * g.shape.cols + inst.col + 1 });
        }
    }

    /// The tiles in parent `pi`'s tracks with their numbers, into `out`.
    fn trackNumbers(m: *const Model, al: Allocator, pi: Parent, out: *std.ArrayList(Numbered)) Allocator.Error!void {
        var n: u32 = 0;
        for (0..m.regionsIn(pi).len) |ri| for (m.ownItems(pi, ri)) |item| if (item.tileOf()) |t| {
            if (m.tileIndex(t) == null or m.tileConst(t).removed or m.prototypeOf(t).spacer) continue;
            n += 1;
            try out.append(al, .{ .tile = t, .n = n });
        };
    }

    /// The text grid cell `row`, `col` of sheet `si` shows: a formula's
    /// result, else its text.
    fn sheetCellShown(m: *const Model, al: Allocator, si: usize, row: usize, col: usize) Allocator.Error![]const u8 {
        var buf: [256]u8 = undefined;
        if (m.sheetFormulaShown(si, row, col, &buf)) |s| return al.dupe(u8, s);
        return al.dupe(u8, m.sheets.items[si].gridCell(row, col));
    }

    /// The sheet cell that drives slot `track` of tile `t` by its sequence
    /// number, if the slot takes its text so.
    pub fn sequenceCellOf(m: *const Model, t: TileId, track: ObjectId) ?struct { sheet: ObjectId, row: u32, col: u32 } {
        const tt = m.tileTrackOf(t, track) orelse return null;
        const sc = tt.sequence orelse return null;
        if (m.sheetIndex(sc.sheet) == null) return null;
        const seq = m.tileSequence(t) orelse return null;
        const c = sc.cellFor(seq.n);
        return .{ .sheet = sc.sheet, .row = c.row, .col = c.col };
    }

    /// Writes every slot that takes its text by sequence number: each
    /// numbered tile's in every track and grid, from the cell its number
    /// reads (past the sheet: empty).
    fn syncSequenceSlots(m: *Model) Error!void {
        const al = m.arena.child_allocator;
        var list: std.ArrayList(Numbered) = .empty;
        defer list.deinit(al);
        for (0..m.parentCount()) |k| {
            const pi = m.parentAt(k);
            for (m.gridsIn(pi)) |g| {
                list.clearRetainingCapacity();
                try m.gridNumbers(al, g, &list);
                try m.writeSequenceSlots(al, list.items);
            }
            list.clearRetainingCapacity();
            try m.trackNumbers(al, pi, &list);
            try m.writeSequenceSlots(al, list.items);
        }
    }

    fn writeSequenceSlots(m: *Model, al: Allocator, tiles: []const Numbered) Error!void {
        for (tiles) |x| {
            const t = x.tile;
            const back_tracks: []const TileTrack = if (m.backOf(t)) |bp| bp.tracks else &.{};
            const back_id: PrototypeId = if (m.backOf(t)) |bp| bp.id else .none;
            for ([_][]const TileTrack{ m.prototypeOf(t).tracks, back_tracks }, [_]PrototypeId{ m.prototypeOf(t).id, back_id }) |list, pid| for (list) |tt| {
                if (m.bindingOf(.{ .tile_slot = .{ .tile = t, .track = tt.id } }) != null) continue;
                if (m.bindingOf(.{ .slot = .{ .prototype = pid, .track = tt.id } })) |bk| {
                    const text = try m.boundText(al, bk, x.n) orelse continue;
                    defer al.free(text);
                    const now = try m.tileTrackText(al, t, tt.id);
                    defer al.free(now);
                    if (!std.mem.eql(u8, now, text)) try m.writeDrivenSlot(t, tt.id, text);
                    continue;
                }
                const sc = tt.sequence orelse continue;
                const c = sc.cellFor(x.n);
                const text = if (m.sheetIndex(sc.sheet)) |si|
                    try m.sheetCellShown(al, si, c.row, c.col)
                else
                    continue;
                defer al.free(text);
                const now = try m.tileTrackText(al, t, tt.id);
                defer al.free(now);
                if (!std.mem.eql(u8, now, text)) try m.writeDrivenSlot(t, tt.id, text);
            };
        }
    }

    /// Slot binding `k`'s text for the tile numbered `n` (in `al`), as a
    /// cell shows a value; null without a calculation.
    fn boundText(m: *Model, al: Allocator, k: usize, n: ?u32) Allocator.Error!?[]const u8 {
        const c = m.sheetCalc() orelse return null;
        // One cell alone, empty: nothing shown (a cell formula shows 0,
        // as Excel's; a label stays blank, ready to type into).
        if (m.boundCell(k)) |bc| if (m.sheetToRead(bc.sheet)) |sh| {
            if (sh.gridCell(bc.row, bc.col).len == 0) return try al.dupe(u8, "");
        };
        const got = if (n) |x| c.boundFor(k, @floatFromInt(x)) else c.boundValue(k);
        const v = got orelse return try al.dupe(u8, if (m.bindingFault(k)) |f| f else "");
        return switch (v) {
            .err => |e| try al.dupe(u8, e.label()),
            .bool => |b| try al.dupe(u8, if (b) "TRUE" else "FALSE"),
            .text => |s| try al.dupe(u8, s),
            .num, .len, .ang => |x| try std.fmt.allocPrint(al, "{d}", .{@round(x * 1e9) / 1e9}),
        };
    }

    // Reference cells ---------------------------------------------------

    /// The object of kind `kind` named `name`: its ID, or null where none
    /// or more than one has that name (`ambiguous` set then).
    pub fn refNamed(m: *const Model, kind: RefKind, name: []const u8, ambiguous: ?*bool) ?ObjectId {
        return m.refNamedFrom(kind, name, ambiguous, null);
    }

    /// As `refNamed`, from a cell of sheet `from`: a row reference names
    /// a row of another sheet (a board's lot row its deed's row, though
    /// both have one name).
    pub fn refNamedFrom(m: *const Model, kind: RefKind, name: []const u8, ambiguous: ?*bool, from: ?usize) ?ObjectId {
        const t = std.mem.trim(u8, name, " ");
        if (t.len == 0) return null;
        var found: ?ObjectId = null;
        var n: usize = 0;
        const S = struct {
            fn look(mm: *const Model, list: anytype, want: []const u8, f: *?ObjectId, count: *usize) void {
                for (list) |x| if (std.mem.eql(u8, mm.nameOf(x), want)) {
                    f.* = x.id;
                    count.* += 1;
                };
            }
        };
        switch (kind) {
            .image => S.look(m, m.image_files.items, t, &found, &n),
            .figure => S.look(m, m.figures.items, t, &found, &n),
            .sketch => S.look(m, m.sketches.items, t, &found, &n),
            .prototype => S.look(m, m.prototypes.items, t, &found, &n),
            .text_style => S.look(m, m.styles.items, t, &found, &n),
            .fill_style => S.look(m, m.fill_styles.items, t, &found, &n),
            .stroke_style => S.look(m, m.stroke_styles.items, t, &found, &n),
            .reference3d => S.look(m, m.references3d.items, t, &found, &n),
            .flow => S.look(m, m.flows.items, t, &found, &n),
            .row => {
                for (m.sheets.items, 0..) |sh, sj| {
                    if (sh.build == null or from == sj) continue;
                    for (sh.dataRows(), 0..) |r, ri| if (r.id != .none and std.mem.eql(u8, sh.key(ri), t)) {
                        found = r.id;
                        n += 1;
                    };
                }
            },
        }
        if (ambiguous) |amb| amb.* = n > 1;
        return if (n == 1) found else null;
    }

    /// The name of object `id` of kind `kind`, while it is there.
    pub fn refName(m: *const Model, kind: RefKind, id: ObjectId) ?[]const u8 {
        if (id == .none) return null;
        const S = struct {
            fn look(mm: *const Model, list: anytype, want: ObjectId) ?[]const u8 {
                for (list) |x| if (x.id == want) return mm.nameOf(x);
                return null;
            }
        };
        return switch (kind) {
            .image => S.look(m, m.image_files.items, id),
            .figure => S.look(m, m.figures.items, id),
            .sketch => S.look(m, m.sketches.items, id),
            .prototype => S.look(m, m.prototypes.items, id),
            .text_style => S.look(m, m.styles.items, id),
            .fill_style => S.look(m, m.fill_styles.items, id),
            .stroke_style => S.look(m, m.stroke_styles.items, id),
            .reference3d => S.look(m, m.references3d.items, id),
            .flow => S.look(m, m.flows.items, id),
            .row => for (m.sheets.items) |sh| {
                for (sh.dataRows(), 0..) |r, ri| if (r.id == id) return sh.key(ri);
            } else null,
        };
    }

    /// Where build sheet row `ri` of sheet `si` reads cells it leaves
    /// empty (plan 7): the row its first row reference column names.
    pub const SheetAt = struct { sheet: *const LegendSheet, ri: usize };

    pub fn rowReferenced(m: *const Model, si: usize, ri: usize) ?SheetAt {
        return m.srcRowReferenced(m.ownSource(si), ri);
    }

    /// A sheet pieces are made from, as the part sees it: the sheet, its
    /// ID here (a workbook's by its own ID), its index among the
    /// part's own sheets (null: a workbook's), and what it makes.
    pub const BuildSrc = struct { sheet: *const LegendSheet, id: ObjectId, own: ?usize, build: ?sheet_model_.SheetBuild };

    /// The part's own sheet `si` as a source (its `build`, if any).
    pub fn ownSource(m: *const Model, si: usize) BuildSrc {
        const sh = m.sheets.items[si];
        return .{ .sheet = sh, .id = sh.id, .own = si, .build = sh.build };
    }

    /// Every sheet the part makes pieces from: its own build sheets, then
    /// its generators' sheets (own or a workbook's), into `out`.
    pub fn buildSources(m: *const Model, al: Allocator, out: *std.ArrayList(BuildSrc)) Allocator.Error!void {
        for (m.sheets.items, 0..) |sh, si| if (sh.build != null) try out.append(al, m.ownSource(si));
        for (m.generators.items) |g| {
            const sh = m.sheetToRead(g.sheet) orelse continue;
            if (sh.build != null) continue;
            try out.append(al, .{ .sheet = sh, .id = g.sheet, .own = m.sheetIndex(g.sheet), .build = g.build });
        }
    }

    /// The source of the pieces made from sheet `id` (as the part names
    /// it), if pieces are made from it.
    pub fn buildSourceOf(m: *const Model, id: ObjectId) ?BuildSrc {
        if (m.sheetIndex(id)) |si| if (m.sheets.items[si].build != null) return m.ownSource(si);
        for (m.generators.items) |g| if (g.sheet == id) {
            const sh = m.sheetToRead(g.sheet) orelse return null;
            return .{ .sheet = sh, .id = g.sheet, .own = m.sheetIndex(g.sheet), .build = g.build };
        };
        return null;
    }

    /// Row `ri` of source `src`: the row its first row reference column
    /// names (plan 7).
    pub fn srcRowReferenced(m: *const Model, src: BuildSrc, ri: usize) ?SheetAt {
        const sh = src.sheet;
        for (0..sh.columnCount()) |ci| {
            const cm = sh.measure(ci);
            if (cm.kind != .reference or cm.of != .row) continue;
            const id = m.srcCellRef(src, ri, ci) orelse return null;
            for (m.sheets.items, 0..) |other, sj| for (other.dataRows(), 0..) |r, rj| {
                if (r.id == id and !(src.own != null and sj == src.own.? and rj == ri)) return .{ .sheet = other, .ri = rj };
            };
            return null;
        }
        return null;
    }

    /// What source `src`'s reference cell (row `ri`, column `ci`) names:
    /// held by ID in the part's own sheets (`cellRef`); a workbook's
    /// names it, looked up in the part by its text.
    pub fn srcCellRef(m: *const Model, src: BuildSrc, ri: usize, ci: usize) ?ObjectId {
        if (src.own) |si| return m.cellRef(si, ri, ci);
        const sh = src.sheet;
        const cm = sh.measure(ci);
        if (cm.kind != .reference or ri >= sh.dataRows().len) return null;
        return m.refNamed(cm.of, sh.dataCell(ri, ci), null);
    }

    pub const RowCell = struct { text: []const u8, kind: ColumnKind };

    /// Row `ri` of sheet `si`'s cell in the column named `name`: its own,
    /// else (empty or no such column) the referenced row's (one step);
    /// null when neither has such a column. `kind` is the column's.
    pub fn rowCellNamed(m: *const Model, si: usize, ri: usize, name: []const u8) ?RowCell {
        return m.srcRowCellNamed(m.ownSource(si), ri, name);
    }

    pub fn srcRowCellNamed(m: *const Model, src: BuildSrc, ri: usize, name: []const u8) ?RowCell {
        var got: ?RowCell = null;
        const sh = src.sheet;
        for (0..sh.columnCount()) |ci| if (LegendSheet.titleIs(sh.title(ci), name)) {
            got = .{ .text = sh.dataCell(ri, ci), .kind = sh.measure(ci).kind };
            break;
        };
        if (got) |g| if (std.mem.trim(u8, g.text, " ").len > 0) return g;
        const ref = m.srcRowReferenced(src, ri) orelse return got;
        const o = ref.sheet;
        for (0..o.columnCount()) |ci| if (LegendSheet.titleIs(o.title(ci), name)) {
            return .{ .text = o.dataCell(ref.ri, ci), .kind = o.measure(ci).kind };
        };
        return got;
    }

    /// The colour `text` names (plan 3): CSS Color notation (`#hex`,
    /// `rgb()`, `lab()`), a document colour's name, or a CSS colour name.
    pub fn colourOf(m: *const Model, text: []const u8) ?art_.Color {
        const t = std.mem.trim(u8, text, " \t");
        if (t.len == 0) return null;
        if (colour_.parse(t)) |v| return v.toSrgb();
        for (m.colours.items) |c| if (colour_.sameName(m.nameOf(c), t)) return c.value.toSrgb();
        if (colour_.parseNamed(t)) |v| return v.toSrgb();
        return null;
    }

    /// Tile `tid`'s colour slots' colours (plan 3): each slot's default,
    /// or its sheet row's where the build sheet it is made from has a
    /// colour column of that name and the cell reads as a colour.
    pub fn tileColours(m: *const Model, al: Allocator, tid: ObjectId) Allocator.Error![]const SlotColour {
        const ti = m.tileIndex(tid) orelse return &.{};
        const t = m.tiles.items[ti];
        const pi = m.protoIndex(t.prototype) orelse return &.{};
        const slots = m.prototypes.items[pi].colours;
        if (slots.len == 0) return &.{};
        const out = try al.alloc(SlotColour, slots.len);
        for (slots, out) |sl, *o| o.* = .{ .name = sl.name, .color = sl.color };
        const made = t.made orelse return out;
        const src = m.buildSourceOf(made.sheet) orelse return out;
        const ri = for (src.sheet.dataRows(), 0..) |_, i| {
            if (rowKey(src.sheet, i) == made.row) break i;
        } else return out;
        for (out) |*o| if (m.srcRowCellNamed(src, ri, o.name)) |cell| {
            if (cell.kind != .colour) continue;
            if (m.colourOf(cell.text)) |col| o.color = col;
        };
        return out;
    }

    /// The colour of tile `tid`'s text in its prototype's track `k`
    /// (plan 3): its colour slot's, else the track's own; null: the ink.
    pub fn tileTextColour(m: *const Model, al: Allocator, tid: ObjectId, k: usize) Allocator.Error!?art_.Color {
        return m.faceTextColour(al, tid, false, k);
    }

    /// The same for its front, or (`back`) its back face's track `k`; a
    /// back's colour slots are its front's (the piece's row).
    pub fn faceTextColour(m: *const Model, al: Allocator, tid: ObjectId, back: bool, k: usize) Allocator.Error!?art_.Color {
        const ti = m.tileIndex(tid) orelse return null;
        const front = m.protoIndex(m.tiles.items[ti].prototype) orelse return null;
        const pi = if (back) (m.protoIndex(m.prototypes.items[front].back) orelse return null) else front;
        const p = m.prototypes.items[pi];
        if (k >= p.tracks.len) return null;
        const tt = p.tracks[k];
        if (tt.colour_slot.len > 0) {
            for (try m.tileColours(al, tid)) |sc| if (std.mem.eql(u8, sc.name, tt.colour_slot)) return sc.color;
        }
        return tt.colour;
    }

    /// The images tile `tile`'s pictures show (`Sketch.picture_links` in
    /// sketch `sk`), by name: a picture named as a reference column of
    /// images in the sheet the tile is made from shows its row's image
    /// there; any other its own (left to the solve).
    pub fn pictureImages(m: *const Model, al: Allocator, sk: sketch_.Sketch, tid: ObjectId) Allocator.Error![]const PictureImage {
        if (sk.picture_links.items.len == 0) return &.{};
        const t = m.tiles.items[m.tileIndex(tid) orelse return &.{}];
        const made = t.made orelse return &.{};
        const src = m.buildSourceOf(made.sheet) orelse return &.{};
        const sh = src.sheet;
        const ri = for (sh.dataRows(), 0..) |_, i| {
            if (rowKey(sh, i) == made.row) break i;
        } else return &.{};
        var out: std.ArrayList(PictureImage) = .empty;
        for (sk.picture_links.items) |l| {
            if (l.name.len == 0) continue;
            for (0..sh.columnCount()) |ci| { const c = sh.titleCell(ci);
                if (!LegendSheet.titleIs(c.text(), l.name)) continue;
                const cm = sh.measure(ci);
                if (cm.kind != .reference or cm.of != .image) continue;
                const id = m.srcCellRef(src, ri, ci) orelse break;
                const ii = m.imageFileIndex(id) orelse break;
                const f = m.image_files.items[ii];
                try out.append(al, .{ .name = l.name, .image = id, .aspect = @as(f64, @floatFromInt(@max(f.px_w, 1))) / @as(f64, @floatFromInt(@max(f.px_h, 1))), .tint = f.tint });
                break;
            }
        }
        return out.items;
    }

    /// What the reference cell of sheet `si`, row `ri`, column `ci` (from
    /// 0, after the name column) names, while it names one object of its
    /// column's kind; null for an empty cell, an unresolved one, or a
    /// column that holds no references.
    pub fn cellRef(m: *const Model, si: usize, ri: usize, ci: usize) ?ObjectId {
        const sh = m.sheets.items[si];
        const cm = sh.measure(ci);
        if (cm.kind != .reference or ri >= sh.dataRows().len) return null;
        if (sh.cellAt(ri + 1, ci + 1)) |c| if (c.link) |l| if (m.refName(cm.of, l.id) != null) return l.id;
        return null;
    }

    /// Whether that cell holds text that names nothing (or more than one
    /// thing) of its column's kind.
    pub fn cellBroken(m: *const Model, si: usize, ri: usize, ci: usize) bool {
        const sh = m.sheets.items[si];
        if (sh.measure(ci).kind != .reference or ri >= sh.dataRows().len) return false;
        const text = std.mem.trim(u8, sh.dataCell(ri, ci), " ");
        return text.len > 0 and m.cellRef(si, ri, ci) == null;
    }

    /// Keeps every reference cell's link (see `CellLink`): a cell edited
    /// since its link was made is looked up again by its text; a linked
    /// object renamed since renames the cell; a cell not linked yet, or
    /// whose object is gone, is linked by its name when one object of its
    /// column's kind has it. Run in `syncSheets`, after every action.
    fn syncSheetRefs(m: *Model) Error!void {
        for (m.sheets.items, 0..) |sh, si| {
            for (0..sh.columnCount()) |ci| {
                const cm = sh.measure(ci);
                if (cm.kind != .reference) continue;
                for (0..sh.dataRows().len) |ri| {
                    const cell = try sh.cellMut(m.a(), ri + 1, ci + 1);
                    if (cell.link == null) cell.link = .{};
                    const link = &cell.link.?;
                    const text = cell.text();
                    if (m.refName(cm.of, link.id)) |now| {
                        if (std.mem.eql(u8, text, link.name)) {
                            // The object renamed: the cell follows it.
                            if (!std.mem.eql(u8, now, link.name)) {
                                const name = try m.a().dupe(u8, now);
                                try cell.setText(m.a(), name);
                                link.name = name;
                                m.revision += 1;
                            }
                            continue;
                        }
                    }
                    // Unlinked, gone, or the cell edited: by its text.
                    const id = m.refNamedFrom(cm.of, text, null, si) orelse .none;
                    if (id != link.id or !std.mem.eql(u8, link.name, text)) {
                        link.* = .{ .id = id, .name = if (id == .none) "" else text };
                        m.revision += 1;
                    }
                }
            }
        }
    }

    // Build sheets ------------------------------------------------------

    /// How many pieces row `row` of build sheet `sh` makes: its quantity
    /// cell as a whole number (empty, missing or not a number: 1).
    pub fn buildQuantity(sh: *const LegendSheet, ri: usize) u32 {
        const b = sh.build orelse return 0;
        return quantityOf(sh, b.quantity, ri);
    }

    /// Row `ri`'s quantity in sheet `sh`'s column named `quantity` (see
    /// `buildQuantity`).
    pub fn quantityOf(sh: *const LegendSheet, quantity: []const u8, ri: usize) u32 {
        const b: struct { quantity: []const u8 } = .{ .quantity = quantity };
        if (b.quantity.len == 0) return 1;
        const col = for (0..sh.columnCount()) |k| { const c = sh.titleCell(k);
            if (LegendSheet.titleIs(c.text(), b.quantity)) break k;
        } else return 1;
        const text = std.mem.trim(u8, sh.dataCell(ri, col), " ");
        if (text.len == 0) return 1;
        const n = std.fmt.parseInt(u32, text, 10) catch return 1;
        return @min(n, 10_000);
    }

    /// The name a build sheet's piece takes: its row's name as an
    /// identifier, its copies after the first with Copy2, Copy3 ….
    fn pieceName(buf: []u8, row_name: []const u8, copy: u32) []const u8 {
        var ib: [96]u8 = undefined;
        const base = names.identifier(&ib, row_name, "Piece");
        if (copy == 0) return std.fmt.bufPrint(buf, "{s}", .{base}) catch base;
        return std.fmt.bufPrint(buf, "{s}Copy{d}", .{ base, copy + 1 }) catch base;
    }

    /// Keeps every build sheet's pieces in step with its rows: a tile of
    /// its prototype for each row's copy, in the sheet's order, together
    /// in its flow (where the first of them was, else at the end); tiles
    /// of rows gone or copies past a row's quantity removed; each named
    /// after its row. Tiles already made are kept, so what was done to
    /// one stays with it. Run after every action, in `syncSheets`.
    /// Whether prototype `p` has a slot named `name` a build sheet's
    /// column fills: a track, a colour slot or a picture.
    fn protoUses(p: TilePrototype, name: []const u8) bool {
        for (p.colours) |sl| if (std.mem.eql(u8, sl.name, name)) return true;
        if (p.sketch) |ps| for (ps.sketch.picture_links.items) |l| if (std.mem.eql(u8, l.name, name)) return true;
        for (p.tracks) |tt| if (std.mem.eql(u8, tt.name, name)) return true;
        return false;
    }

    /// The prototype row `ri` of build sheet `si` makes (plan 3): the one
    /// its first prototype reference column names, else the sheet's.
    pub fn rowPrototype(m: *const Model, si: usize, ri: usize) PrototypeId {
        return m.srcRowPrototype(m.ownSource(si), ri);
    }

    pub fn srcRowPrototype(m: *const Model, src: BuildSrc, ri: usize) PrototypeId {
        const sh = src.sheet;
        const b = src.build orelse return .none;
        for (0..sh.columnCount()) |ci| {
            const cm = sh.measure(ci);
            if (cm.kind != .reference or cm.of != .prototype) continue;
            if (m.srcCellRef(src, ri, ci)) |id| if (m.protoIndex(id) != null) return id;
            break;
        }
        return b.prototype;
    }

    pub fn syncBuildSheets(m: *Model) Error!void {
        const al = m.arena.child_allocator;
        // Rows are held by ID (a workbook's by `rowKey`).
        for (m.sheets.items) |sh| if (sh.build != null) for (sh.dataRows()) |*row| if (row.id == .none) {
            row.id = m.newId();
            m.revision += 1;
        };
        var srcs: std.ArrayList(BuildSrc) = .empty;
        defer srcs.deinit(al);
        try m.buildSources(al, &srcs);
        for (srcs.items) |src| {
            const sh = src.sheet;
            const b = src.build.?;
            const fi = m.flowIndex(b.flow) orelse continue;
            if (m.protoIndex(b.prototype) == null) continue;
            const Key = struct { row: ObjectId, copy: u32, ri: usize, proto: PrototypeId };
            var wanted: std.ArrayList(Key) = .empty;
            defer wanted.deinit(al);
            for (sh.dataRows(), 0..) |_, ri| {
                const key = rowKey(sh, ri);
                if (key == .none) continue;
                // A blank row (a worksheet's rows past its content) makes
                // nothing.
                const blank = std.mem.trim(u8, sh.key(ri), " ").len == 0 and for (0..sh.columnCount()) |ci| {
                    if (std.mem.trim(u8, sh.dataCell(ri, ci), " ").len > 0) break false;
                } else true;
                if (blank) continue;
                const q = quantityOf(sh, b.quantity, ri);
                const pr = m.srcRowPrototype(src, ri);
                for (0..q) |c| try wanted.append(al, .{ .row = key, .copy = @intCast(c), .ri = ri, .proto = pr });
            }
            // What the flow holds of it now, in order.
            var have: std.ArrayList(TileId) = .empty;
            defer have.deinit(al);
            var first: ?usize = null;
            for (m.flows.items[fi].items.items, 0..) |item, k| {
                const t = item.tileOf() orelse continue;
                const made = m.tileConst(t).made orelse continue;
                if (made.sheet != src.id) continue;
                if (first == null) first = k;
                try have.append(al, t);
            }
            // Its pieces elsewhere (taken out of the flow by hand) are
            // dropped; they are made again here.
            var same = have.items.len == wanted.items.len;
            if (same) for (have.items, wanted.items) |t, w| {
                const tl = m.tileConst(t);
                if (tl.made.?.row != w.row or tl.made.?.copy != w.copy or tl.prototype != w.proto) {
                    same = false;
                    break;
                }
            };
            if (!same) {
                var old: std.AutoHashMapUnmanaged([2]u128, TileId) = .empty;
                defer old.deinit(al);
                for (m.tiles.items) |t| {
                    if (t.removed) continue;
                    const made = t.made orelse continue;
                    if (made.sheet != src.id) continue;
                    try old.put(al, .{ @backingInt(made.row), made.copy }, t.id);
                }
                // Out of the flow, then back in the sheet's order.
                const f = m.flows.items[fi];
                var k: usize = 0;
                while (k < f.items.items.len) {
                    const t = f.items.items[k].tileOf();
                    if (t != null and m.tileConst(t.?).made != null and m.tileConst(t.?).made.?.sheet == src.id) {
                        _ = f.items.orderedRemove(k);
                    } else k += 1;
                }
                var at = @min(first orelse f.items.items.len, f.items.items.len);
                for (wanted.items) |w| {
                    const size = m.pieceSize(w.proto, b.flow);
                    const id = if (old.fetchRemove(.{ @backingInt(w.row), w.copy })) |kv| kv.value else blk: {
                        var nb: [128]u8 = undefined;
                        var fb: [128]u8 = undefined;
                        const want = pieceName(&nb, sh.key(w.ri), w.copy);
                        const name = m.freshOrSame(&fb, .keys, want, "Piece");
                        const id = try m.addTile(.{ .designator = name, .prototype = w.proto, .w = size.x, .h = size.y });
                        m.tile(id).made = .{ .sheet = src.id, .row = w.row, .copy = w.copy };
                        break :blk id;
                    };
                    // Its row names another prototype: made again in place.
                    if (m.tile(id).prototype != w.proto) {
                        m.tile(id).prototype = w.proto;
                        m.tile(id).w = size.x;
                        m.tile(id).h = size.y;
                    }
                    try m.flows.items[fi].items.insert(m.a(), at, .{ .what = .{ .tile = id } });
                    at += 1;
                }
                var it = old.valueIterator();
                while (it.next()) |t| {
                    m.unplace(t.*);
                    m.tile(t.*).removed = true;
                }
                m.revision += 1;
            }
            // Names follow the rows' (a rename of the row renames them).
            for (m.flows.items[fi].items.items) |item| {
                const t = item.tileOf() orelse continue;
                const made = m.tileConst(t).made orelse continue;
                if (made.sheet != src.id) continue;
                const ri = for (sh.dataRows(), 0..) |_, k| {
                    if (rowKey(sh, k) == made.row) break k;
                } else continue;
                var nb: [128]u8 = undefined;
                const want = pieceName(&nb, sh.key(ri), made.copy);
                if (std.mem.eql(u8, m.tileConst(t).designator, want)) continue;
                var ib: [96]u8 = undefined;
                const base = names.identifier(&ib, sh.key(ri), "Piece");
                // A name another tile holds is left; the piece keeps its own
                // unless it no longer starts from its row's.
                if (m.findTile(want) != null) {
                    if (std.mem.startsWith(u8, m.tileConst(t).designator, base)) continue;
                    var fb: [128]u8 = undefined;
                    m.tile(t).designator = try m.a().dupe(u8, m.freshOrSame(&fb, .keys, want, "Piece"));
                } else m.tile(t).designator = try m.a().dupe(u8, want);
                m.revision += 1;
            }
        }
    }

    /// Row `ri` of sheet `sh` as the pieces made from it hold it: its own
    /// ID, else (a row never given one: a workbook's, whose part makes no
    /// pieces) one taken from its track's 128-bit ID, bit 30 set (never a
    /// counter's, nor a linked row's).
    pub fn rowKey(sh: *const LegendSheet, ri: usize) ObjectId {
        const rows = sh.dataRows();
        if (ri >= rows.len) return .none;
        if (rows[ri].id != .none) return rows[ri].id;
        if (ri + 1 >= sh.cells.table.rows.len()) return .none;
        const t: u128 = @intFromEnum(sh.cells.table.rows.at(@intCast(ri + 1)));
        return @enumFromInt(t);
    }

    /// Pieces of `prototype` made in flow `into` from the rows of sheet
    /// `sheet` (the part's own, or a workbook's by its own ID),
    /// `quantity` the column giving each row's count ("" for one each):
    /// a build sheet held in the part. Returns its ID.
    pub fn addGenerator(m: *Model, sheet: ObjectId, prototype: PrototypeId, into: ObjectId, quantity: []const u8) Error!ObjectId {
        if (m.protoIndex(prototype) == null) return error.NoSuchPrototype;
        if (m.flowIndex(into) == null) return error.NoSuchObject;
        const sh = m.sheetToRead(sheet) orelse return error.NoSuchObject;
        if (sh.build != null) return error.Conflict;
        for (m.generators.items) |g| if (g.sheet == sheet) return error.Conflict;
        const id = m.newId();
        try m.generators.append(m.a(), .{ .id = id, .sheet = sheet, .build = .{ .prototype = prototype, .flow = into, .quantity = try m.a().dupe(u8, quantity) } });
        m.revision += 1;
        try m.syncSheets();
        return id;
    }

    /// The size, u, of a piece of `prototype` made into flow `flow`: its
    /// smallest along and across the flow's first track, as `insertTile`
    /// makes one. (x, y): width and height.
    fn pieceSize(m: *Model, prototype: PrototypeId, into: ObjectId) geom.Point {
        var major: Major = .row;
        if (m.flowIndex(into)) |fi| {
            var it = m.flows.items[fi].trackIds();
            while (it.next()) |tid| if (m.trackById(tid)) |t| {
                major = m.trackPtr(t).major();
                break;
            };
        }
        const p = m.proto(prototype).*;
        const along = p.smallest(major, .along);
        const across = p.smallest(major, .across);
        return if (major == .row) .{ .x = along, .y = across } else .{ .x = across, .y = along };
    }

    /// A new build sheet named `name` (made fresh among sheets) making
    /// pieces of `prototype` in flow `flow`: a column for each of the
    /// prototype's slots and a Quantity column, and one row, so one piece
    /// is made at once. Returns its ID.
    pub fn addBuildSheet(m: *Model, name: []const u8, prototype: PrototypeId, into: ObjectId) Error!ObjectId {
        if (m.protoIndex(prototype) == null) return error.NoSuchPrototype;
        if (m.flowIndex(into) == null) return error.NoSuchObject;
        var sh: LegendSheet = .{ .id = m.newId(), .name = try m.a().dupe(u8, name), .scope = .none };
        const back_tracks: []const TileTrack = if (m.proto(prototype).back != .none and m.protoIndex(m.proto(prototype).back) != null) m.proto(m.proto(prototype).back).tracks else &.{};
        for ([_][]const TileTrack{ m.proto(prototype).tracks, back_tracks }) |list| for (list) |tt| {
            if (tt.text.len > 0) continue;
            try sh.addColumn(m.a(), try m.a().dupe(u8, tt.name), .{});
        };
        try sh.addColumn(m.a(), "Quantity", .{ .kind = .number });
        // A column of colours for each colour slot.
        for (m.proto(prototype).colours) |sl| {
            try sh.addColumn(m.a(), try m.a().dupe(u8, sl.name), .{ .kind = .colour });
        }
        // A column of images for each picture its sketch names.
        if (m.proto(prototype).sketch) |ps| for (ps.sketch.picture_links.items) |l| {
            if (l.name.len == 0) continue;
            try sh.addColumn(m.a(), try m.a().dupe(u8, l.name), .{ .kind = .reference, .of = .image });
        };
        sh.build = .{ .prototype = prototype, .flow = into, .quantity = "Quantity" };
        var ib: [96]u8 = undefined;
        var nb: [100]u8 = undefined;
        const base = names.identifier(&ib, m.nameOf(m.proto(prototype)), "Piece");
        try sh.appendRow(m.a(), .{ .id = m.newId() }, &.{try m.a().dupe(u8, std.fmt.bufPrint(&nb, "{s}1", .{base}) catch "Piece1")});
        for (0..sh.columnCount()) |ci| if (std.mem.eql(u8, sh.title(ci), "Quantity")) {
            try sh.setDataCell(m.a(), 0, ci, "1");
        };
        _ = try m.adopt("sheets", sh);
        try m.syncSheets();
        m.revision += 1;
        return sh.id;
    }

    /// Makes sheet `id` a build sheet making pieces of `prototype` in flow
    /// `flow` (both `.none`: it stops, see `stopBuildSheet`).
    pub fn setSheetBuild(m: *Model, id: ObjectId, prototype: PrototypeId, into: ObjectId) Error!void {
        const sh = try m.sheetById(id);
        if (sh.readOnly() or sh.texts or sh.data) return error.Sealed;
        if (prototype == .none and into == .none) return m.stopBuildSheet(id);
        if (m.protoIndex(prototype) == null) return error.NoSuchPrototype;
        if (m.flowIndex(into) == null) return error.NoSuchObject;
        const quantity = if (sh.build) |b| b.quantity else "";
        sh.build = .{ .prototype = prototype, .flow = into, .quantity = quantity };
        sh.scope = .none;
        try m.syncSheets();
        m.revision += 1;
    }

    /// Sets the column build sheet `id` reads its rows' quantities from,
    /// by name ("" for none: one piece a row).
    pub fn setSheetQuantity(m: *Model, id: ObjectId, column: []const u8) Error!void {
        const sh = try m.sheetById(id);
        if (sh.build == null) return error.NoSuchObject;
        sh.build.?.quantity = try m.a().dupe(u8, column);
        try m.syncSheets();
        m.revision += 1;
    }

    /// Stops build sheet `id` making pieces: those it made stay, as
    /// ordinary tiles holding what they show.
    pub fn stopBuildSheet(m: *Model, id: ObjectId) Error!void {
        const sh = try m.sheetById(id);
        if (sh.build == null) return;
        sh.build = null;
        for (m.tiles.items) |*t| if (t.made) |made| if (made.sheet == id) {
            t.made = null;
        };
        m.revision += 1;
    }

    /// A piece build sheet `made.sheet` made was removed: its row makes one
    /// fewer (a Quantity column is added, holding 1 for the other rows,
    /// when the sheet had none), and its later copies move down one, so
    /// each keeps what was done to it.
    fn lowerQuantity(m: *Model, made: TileMade) Error!void {
        const si = m.sheetIndex(made.sheet) orelse return;
        const sh = m.sheets.items[si];
        if (sh.build == null) return;
        const ri = for (sh.dataRows(), 0..) |_, k| {
            if (rowKey(sh, k) == made.row) break k;
        } else return;
        const n = buildQuantity(sh, ri);
        var col = for (0..sh.columnCount()) |k| { const c = sh.titleCell(k);
            if (sh.build.?.quantity.len > 0 and LegendSheet.titleIs(c.text(), sh.build.?.quantity)) break k;
        } else null;
        if (col == null) {
            const k = sh.columnCount();
            try sh.addColumn(m.a(), "Quantity", .{ .kind = .number });
            for (0..sh.dataRows().len) |r| try sh.setDataCell(m.a(), r, k, "1");
            sh.build.?.quantity = "Quantity";
            col = k;
        }
        var nb: [16]u8 = undefined;
        try sh.setDataCell(m.a(), ri, col.?, try m.a().dupe(u8, std.fmt.bufPrint(&nb, "{d}", .{if (n > 0) n - 1 else 0}) catch "0"));
        for (m.tiles.items) |*t| if (t.made) |*tm| if (!t.removed and tm.sheet == made.sheet and tm.row == made.row and tm.copy > made.copy) {
            tm.copy -= 1;
        };
        m.revision += 1;
    }

    /// A new legend sheet named `name` over scope `scope` (a grid's, a
    /// track's or a panel's ID), with columns for the slots `columns` and
    /// no rows. Returns its ID.
    pub fn addSheet(m: *Model, name: []const u8, scope: ObjectId, columns: []const []const u8) Error!ObjectId {
        if (!m.isScope(scope)) return error.NoSuchObject;
        var sh: LegendSheet = .{ .id = m.newId(), .name = try m.a().dupe(u8, name), .scope = scope };
        for (columns) |c| try sh.addColumn(m.a(), try m.a().dupe(u8, c), .{});
        _ = try m.adopt("sheets", sh);
        m.revision += 1;
        return sh.id;
    }

    /// A legend sheet for the keys in scope `scope`, holding what their
    /// slots hold now (nothing changes on them): a row for each key, by
    /// its name, and a column for each slot name its keys and the tiles
    /// beside them have, in their prototypes' order. Named `name`.
    /// Returns its ID.
    pub fn makeSheet(m: *Model, name: []const u8, scope: ObjectId) Error!ObjectId {
        if (!m.isScope(scope)) return error.NoSuchObject;
        const al = m.arena.child_allocator;
        var keys: std.ArrayList(TileId) = .empty;
        defer keys.deinit(al);
        try m.scopeTiles(al, scope, &keys);
        var near: std.ArrayList(TileId) = .empty;
        defer near.deinit(al);
        var cols: std.ArrayList([]const u8) = .empty;
        defer cols.deinit(al);
        for (keys.items) |k| {
            near.clearRetainingCapacity();
            try m.companions(al, k, &near);
            for (near.items) |t| for (m.prototypeOf(t).tracks) |tt| {
                for (cols.items) |c| {
                    if (std.mem.eql(u8, c, tt.name)) break;
                } else try cols.append(al, tt.name);
            };
        }
        const id = try m.addSheet(name, scope, cols.items);
        const sh = m.sheets.items[m.sheetIndex(id).?];
        for (keys.items) |k| {
            try sh.appendRow(m.a(), .{ .target = k }, &.{try m.a().dupe(u8, m.tileConst(k).designator)});
            const ri = sh.dataRows().len - 1;
            near.clearRetainingCapacity();
            try m.companions(al, k, &near);
            for (0..sh.columnCount()) |_ci| { const c = sh.titleCell(_ci);
                var text: []const u8 = "";
                for (near.items) |t| if (m.tileTrackNamed(t, c.text())) |track| {
                    const got = try m.tileTrackText(m.a(), t, track);
                    if (got.len > 0) {
                        text = got;
                        break;
                    }
                };
                try sh.setDataCell(m.a(), ri, _ci, text);
            }
        }
        try m.syncSheets();
        return id;
    }

    /// Legend sheet `id` made a plain sheet whose cells keys' slots are
    /// bound to (the FreeCAD way, Mnemopyx 2026-12-13): each row's key,
    /// and the tiles beside it, hold `=Sheet.C4` on each slot a column
    /// names (a binding per tile, `BindTarget.tile_slot`), so the cell
    /// still drives the slot and typing on the slot edits the cell. The
    /// sheet then drives nothing itself (`data`, no scope, rows linked to
    /// nothing). Returns how many bindings it made.
    pub fn legendToBindings(m: *Model, id: ObjectId) Error!usize {
        const si = m.sheetIndex(id) orelse return error.NoSuchObject;
        const al = m.arena.child_allocator;
        {
            const sh = m.sheets.items[si];
            if (sh.texts or sh.data or sh.build != null or sh.builtin.len > 0) return 0;
        }
        var near: std.ArrayList(TileId) = .empty;
        defer near.deinit(al);
        var made: usize = 0;
        const rows = m.sheets.items[si].dataRows().len;
        for (0..rows) |ri| {
            const sh = m.sheets.items[si];
            const key = sh.dataRows()[ri].target;
            if (m.tileIndex(key) == null or m.tileConst(key).removed) continue;
            near.clearRetainingCapacity();
            try m.companions(al, key, &near);
            for (0..sh.columnCount()) |ci| {
                const title = sh.titleCell(ci).text();
                for (near.items) |t| {
                    const track = m.tileTrackNamed(t, title) orelse continue;
                    const target: BindTarget = .{ .tile_slot = .{ .tile = t, .track = track } };
                    if (m.bindingOf(target) != null) continue;
                    const text = try m.cellFormula(sh.name, ri + 1, ci + 1);
                    try m.bindings.append(m.a(), .{ .id = m.newId(), .target = target, .formula = .{ .source = text } });
                    made += 1;
                }
            }
        }
        const sh = m.sheets.items[si];
        sh.data = true;
        sh.scope = .none;
        for (sh.grid.items) |*r| r.target = .none;
        m.revision += 1;
        try m.syncSheets();
        return made;
    }

    /// `=Sheet.C4`: a formula naming sheet `sheet`'s grid cell `row`,
    /// `col` (A1 = 0, 0), the sheet's name as a name part (`_` for what
    /// a name cannot hold). In the model's arena.
    fn cellFormula(m: *Model, sheet: []const u8, row: usize, col: usize) Allocator.Error![]const u8 {
        var text: std.ArrayList(u8) = .empty;
        try text.append(m.a(), '=');
        for (sheet) |c| try text.append(m.a(), if (std.ascii.isAlphanumeric(c) or c == '_') c else '_');
        try text.append(m.a(), '.');
        try @import("graven_core").address.a1.printCell(.{ @intCast(row), @intCast(col) }, false, false, &text, m.a());
        return text.items;
    }

    /// The grid column a text sheet's row `ri` shows: its shown column's
    /// cell, or the default's where that is empty.
    fn textShownCol(sh: *const LegendSheet, ri: usize) usize {
        const col = @min(sh.shown, sh.columnCount() -| 1);
        return 1 + (if (sh.dataCell(ri, col).len == 0) 0 else col);
    }

    /// Text sheet `id` made bindings: each row's holder (a track, or a
    /// caption's base, whose uses follow it) holds `=Texts.C4`, its row's
    /// cell in the column shown (the default's where that is empty); the
    /// rows then link to nothing. Choosing another column
    /// (`setSheetShown`) binds them again. Returns how many it made.
    pub fn textsToBindings(m: *Model, id: ObjectId) Error!usize {
        const si = m.sheetIndex(id) orelse return error.NoSuchObject;
        if (!m.sheets.items[si].texts) return 0;
        var made: usize = 0;
        const rows = m.sheets.items[si].dataRows().len;
        for (0..rows) |ri| {
            const sh = m.sheets.items[si];
            const link = sh.dataRows()[ri].target;
            if (link == .none or m.linkedName(link) == null) continue;
            const found = m.textHolder(link) orelse continue;
            const target: BindTarget = .{ .track = found };
            if (m.bindingOf(target) != null) continue;
            const text = try m.cellFormula(sh.name, ri + 1, textShownCol(sh, ri));
            try m.bindings.append(m.a(), .{ .id = m.newId(), .target = target, .formula = .{ .source = text } });
            made += 1;
        }
        for (m.sheets.items[si].grid.items) |*r| r.target = .none;
        m.revision += 1;
        try m.syncSheets();
        return made;
    }

    /// The track a text sheet's row linked to `link` writes: that track,
    /// or the base of the caption `link` (not one of its copies).
    fn textHolder(m: *Model, link: ObjectId) ?ObjectId {
        for (0..m.parentCount()) |k| for (m.regionsIn(m.parentAt(k))) |*r| {
            if (r.dial != .none) continue;
            if (r.id == link or (r.caption == link and !m.isCaptionCopy(r))) return r.id;
        };
        return null;
    }

    // Sheets out of parts (Mnemopyx, 2026-12-13: sheets live in
    // projects; one move, after bindings) --------------------------------

    /// Sets the cell of sheet `id` at row `row`, column `col`: column 0
    /// is the row's name (renaming what it is linked to too), the
    /// others the columns' slots, which follow.
    pub fn setSheetCell(m: *Model, id: ObjectId, row: usize, col: usize, text: []const u8) Error!void {
        const sh = try m.sheetById(id);
        if (sh.readOnly()) return error.Sealed;
        if (row >= sh.dataRows().len or col > sh.columnCount()) return error.NoSuchItem;
        if (col == 0) {
            // The name: the object it is linked to is renamed with it
            // (a row not yet linked looks its new name up).
            if (std.mem.eql(u8, sh.key(row), text)) return;
            const al = m.arena.child_allocator;
            // A build sheet's pieces take the new name as they sync.
            if (sh.build == null) if (try m.sheetRowLink(al, sh, row)) |t| try m.renameLinked(t, text);
            for (m.param_links.items) |*l| if (l.sheet == id and std.mem.eql(u8, l.row, sh.key(row))) {
                l.row = try m.a().dupe(u8, text);
            };
            try m.sheets.items[m.sheetIndex(id).?].setKey(m.a(), row, try m.a().dupe(u8, text));
        } else {
            try sh.setDataCell(m.a(), row, col - 1, try m.a().dupe(u8, text));
        }
        try m.syncSheets();
        m.revision += 1;
    }

    /// Adds a row for key `key` to sheet `id` at `at` (null: last), its
    /// cells empty.
    pub fn addSheetRow(m: *Model, id: ObjectId, at: ?usize, key: []const u8) Error!void {
        const sh = try m.sheetById(id);
        if (sh.readOnly()) return error.Sealed;
        const k = @min(at orelse sh.dataRows().len, sh.dataRows().len);
        try sh.insertRow(m.a(), k, .{}, &.{try m.a().dupe(u8, key)});
        try m.syncSheets();
        m.revision += 1;
    }

    /// Removes row `row` of sheet `id`: its key's slots keep what they
    /// hold, no longer driven.
    pub fn removeSheetRow(m: *Model, id: ObjectId, row: usize) Error!void {
        const sh = try m.sheetById(id);
        if (sh.readOnly()) return error.Sealed;
        if (row >= sh.dataRows().len) return error.NoSuchItem;
        try sh.removeRow(m.a(), row);
        try m.syncSheets();
        m.revision += 1;
    }

    /// Adds a column for slot `slot` to sheet `id` at `at` (null: last),
    /// each row's cell holding what its key's slot holds now.
    pub fn addSheetColumn(m: *Model, id: ObjectId, at: ?usize, slot: []const u8) Error!void {
        const si = m.sheetIndex(id) orelse return error.NoSuchObject;
        const al = m.arena.child_allocator;
        const sh = m.sheets.items[si];
        if (sh.readOnly()) return error.Sealed;
        const k = @min(at orelse sh.columnCount(), sh.columnCount());
        try sh.insertColumn(m.a(), k, try m.a().dupe(u8, slot), .{});
        var near: std.ArrayList(TileId) = .empty;
        defer near.deinit(al);
        for (0..sh.dataRows().len) |ri| {
            var text: []const u8 = "";
            if (try m.keyInScope(al, sh.scope, sh.key(ri))) |key| {
                near.clearRetainingCapacity();
                try m.companions(al, key, &near);
                for (near.items) |t| if (m.tileTrackNamed(t, slot)) |track| {
                    const got = try m.tileTrackText(m.a(), t, track);
                    if (got.len > 0) {
                        text = got;
                        break;
                    }
                };
            }
            try sh.setDataCell(m.a(), ri, k, text);
        }
        try m.syncSheets();
        m.revision += 1;
    }

    /// Removes column `col` (from 0, after the name column) of sheet `id`:
    /// its slots keep what they hold, no longer driven.
    pub fn removeSheetColumn(m: *Model, id: ObjectId, col: usize) Error!void {
        const sh = try m.sheetById(id);
        if (sh.readOnly()) return error.Sealed;
        if (col >= sh.columnCount()) return error.NoSuchItem;
        try sh.removeColumn(m.a(), col);
        try m.syncSheets();
        m.revision += 1;
    }


    /// Merges the block of sheet `id` from grid row `row`, column `col`
    /// (A1 = 0, 0), `rows` by `cols` into one cell
    /// (`CellMerge`); `across`: each of its rows on its own (Excel's Merge
    /// Across). Merges it meets join it. A single cell merges nothing.
    pub fn mergeSheetCells(m: *Model, id: ObjectId, row: usize, col: usize, rows: usize, cols: usize, across: bool) Error!void {
        const sh = try m.sheetById(id);
        if (sh.readOnly()) return error.Sealed;
        if (!try sheet_edit_.merge(sh, m.a(), row, col, rows, cols, across)) return;
        try m.syncSheets();
        m.revision += 1;
    }

    /// Splits every merge of sheet `id` that meets the block from row
    /// `row`, column `col`, `rows` by `cols`: its cells shown again, each
    /// with the text it kept.
    pub fn unmergeSheetCells(m: *Model, id: ObjectId, row: usize, col: usize, rows: usize, cols: usize) Error!void {
        const sh = try m.sheetById(id);
        if (sh.readOnly()) return error.Sealed;
        if (!try sheet_edit_.unmerge(sh, m.a(), row, col, rows, cols)) return;
        try m.syncSheets();
        m.revision += 1;
    }

/// A new worksheet (the owner, 2026-12-11: "a way to create a new
    /// worksheet"): a data sheet standing on its own (no scope, driving no
    /// slot), `cols` number columns and `rows` rows, every cell empty, the
    /// names (column A) and titles (row 1) too: a formula names a cell by
    /// its address (`B2`) until they are filled in (`R1.Qty`).
    pub fn addWorksheet(m: *Model, name: []const u8, cols: usize, rows: usize) Error!ObjectId {
        var sh: LegendSheet = .{ .id = m.newId(), .name = try m.a().dupe(u8, name), .scope = .none, .data = true };
        // Column A (the names) and row 1 (the titles) start empty, like
        // every other cell, and every column general: a spreadsheet's
        // (the owner, 2026-12-11).
        for (0..cols) |_| {
            try sh.addColumn(m.a(), "", .{ .kind = .general });
        }
        try sh.ensureTitles(m.a());
        try sh.setGridCell(m.a(), 0, 0, "");
        sh.formats.items[0] = .{ .kind = .general };
        for (0..rows) |_| try sh.appendRow(m.a(), .{}, &.{});
        _ = try m.adopt("sheets", sh);
        m.revision += 1;
        try m.syncSheets();
        return sh.id;
    }

    /// A worksheet named `name` (made unique: "Data 2") holding `texts`,
    /// `cols` to a row, row by row from A1, each kept as given (a
    /// formula's text starts with `=`): a sheet read from another
    /// program's file (.xlsx), `merges` its merged blocks, `style` its
    /// style's properties. Every column general. Returns its ID.
    /// Every sheet's style made to inherit the workbook's.
    pub fn syncInherited(m: *Model) void {
        for (m.sheets.items) |sh| sh.style.inherited = m.workbook_style.props.items;
    }

    /// Sets `key: value` in the workbook's own style (an empty value
    /// clears it): every sheet inherits it under its own properties.
    pub fn setWorkbookStyle(m: *Model, key: []const u8, value: []const u8) Error!void {
        const al = m.arena.allocator();
        try m.workbook_style.set(al, .{}, try al.dupe(u8, key), try al.dupe(u8, value));
        try m.syncSheets();
    }

    pub fn addWorksheetGrid(m: *Model, name: []const u8, cols: usize, texts: []const []const u8, merges: []const CellMerge, style: []const sheet_style.Prop, facets: []const sheet_model_.FacetNode) Error!ObjectId {
        if (cols == 0) return error.BadValue;
        const rows = (texts.len + cols - 1) / cols;
        const base = if (std.mem.trim(u8, name, " ").len > 0) std.mem.trim(u8, name, " ") else "Sheet";
        var unique = try m.a().dupe(u8, base);
        var k: usize = 2;
        while (for (m.sheets.items) |o| {
            if (std.mem.eql(u8, o.name, unique)) break true;
        } else false) : (k += 1) unique = try std.fmt.allocPrint(m.a(), "{s}{d}", .{ base, k });
        var sh: LegendSheet = .{ .id = m.newId(), .name = unique, .scope = .none, .data = true };
        for (0..@max(cols, 2) - 1) |_| try sh.addColumn(m.a(), "", .{ .kind = .general });
        try sh.ensureTitles(m.a());
        try sh.setGridCell(m.a(), 0, 0, "");
        sh.formats.items[0] = .{ .kind = .general };
        for (0..@max(rows, 2) - 1) |_| try sh.appendRow(m.a(), .{}, &.{});
        for (texts, 0..) |t, i| if (t.len > 0) try sh.setGridCell(m.a(), i / cols, i % cols, try m.a().dupe(u8, t));
        // Merged blocks (their covered cells hold nothing, as Excel keeps
        // them), each within the grid and apart from the others.
        for (merges) |g| {
            if (g.rows * g.cols < 2 or g.row + g.rows > @max(rows, 2) or g.col + g.cols > @max(cols, 2)) continue;
            for (try sh.mergeList(m.a())) |o| {
                if (o.meets(g)) break;
            } else try sh.addMerge(m.a(), g);
        }
        // Its style, each property as given (unknown keys kept).
        for (style) |p| try sh.style.props.append(m.a(), .{ .target = p.target, .key = try m.a().dupe(u8, p.key), .value = try m.a().dupe(u8, p.value) });
        // Its structured facets, cells by position now held by row and
        // column IDs (past the grid: by position still).
        try sh.ensureTracks(m.a());
        for (facets) |f| {
            const attrs = try m.a().alloc(@import("graven_core").facet.node.Attr, f.attrs.len);
            for (f.attrs, attrs) |x, *y| y.* = .{ .name = try m.a().dupe(u8, x.name), .value = switch (x.value) {
                .text => |t| .{ .text = try m.a().dupe(u8, t) },
                .place => |pl| if (sh.areaOf(pl)) |ar| .{ .area = ar } else x.value,
                else => x.value,
            } };
            try sh.facets.append(m.a(), .{ .depth = f.depth, .name = try m.a().dupe(u8, f.name), .attrs = attrs, .text = try m.a().dupe(u8, f.text) });
        }
        _ = try m.adopt("sheets", sh);
        m.revision += 1;
        try m.syncSheets();
        return sh.id;
    }

    /// Sheet `sh`'s grid from table `t`: A1 its name column's header,
    /// row 1 its columns' titles (a length's or an angle's with its unit,
    /// "Diameter (mm)"), each column's format its measure.
    fn fillSheet(m: *Model, sh: *LegendSheet, t: *const datasheets_.Parsed) Error!void {
        try sh.ensureTitles(m.a());
        try sh.setGridCell(m.a(), 0, 0, try m.a().dupe(u8, t.name_title));
        for (t.columns) |c| try sh.addColumn(m.a(), try titleWithUnit(m.a(), c.name, c.measure), c.measure);
        for (t.rows) |r| {
            const texts = try m.a().alloc([]const u8, r.len);
            for (r, texts) |cell, *x| x.* = try m.a().dupe(u8, cell);
            try sh.appendRow(m.a(), .{}, texts);
        }
    }

    /// A column's letters as a spreadsheet names it: A … Z, AA, AB ….
    pub fn columnLetters(al: Allocator, col: usize) Allocator.Error![]const u8 {
        var buf: [8]u8 = undefined;
        var i: usize = buf.len;
        var n = col + 1;
        while (n > 0) {
            n -= 1;
            i -= 1;
            buf[i] = 'A' + @as(u8, @intCast(n % 26));
            n /= 26;
        }
        return al.dupe(u8, buf[i..]);
    }

    /// Commits a block of edits to sheet `id` (`graven_sheet`'s
    /// `block.zig`) whole: its edits in order (the sheet's own through
    /// `graven_sheet`'s `edit.zig`; a row's name and a column made from
    /// slots here, as the document must see them) with syncing held, then
    /// formulas and what sheets drive synced once. One action, so one
    /// undo step.
    pub fn applySheetBlock(m: *Model, id: ObjectId, edits: []const sheet_block_.Edit) Error!void {
        if ((try m.sheetById(id)).readOnly()) return error.Sealed;
        {
            m.sheet_hold += 1;
            defer m.sheet_hold -= 1;
            var inv: std.ArrayList(sheet_block_.Edit) = .empty;
            for (edits) |e| {
                if (sheet_edit_.sheetOnly(e)) {
                    _ = try sheet_edit_.apply(try m.sheetById(id), m.a(), e, if (sheet_undo != null) &inv else null);
                } else switch (e) {
                    .cell => |c| {
                        // A row's name (column A): what it names renamed.
                        try sheet_edit_.grow(try m.sheetById(id), m.a(), c.row, c.col);
                        try m.setSheetCell(id, c.row - 1, c.col, c.text);
                    },
                    .insert_column => |c| try m.addSheetColumn(id, c.at, c.title),
                    else => unreachable,
                }
                if (!sheet_edit_.sheetOnly(e)) if (sheet_undo) |u| {
                    u.whole = false;
                };
            }
            if (sheet_undo) |u| {
                u.sheet = id;
                u.edits = inv.items;
            }
        }
        try m.syncSheets();
        m.revision += 1;
    }

    /// A block of sheet `from`'s cells cut and pasted on sheet `to`
    /// (`graven_sheet.book.moveAcross`): moved, references following.
    pub fn moveSheetCells(m: *Model, from: ObjectId, row: usize, col: usize, rows: usize, cols: usize, to: ObjectId, to_row: usize, to_col: usize) Error!void {
        if ((try m.sheetById(from)).readOnly() or (try m.sheetById(to)).readOnly()) return error.Sealed;
        const fi = m.sheetIndex(from) orelse return error.NoSuchItem;
        const ti = m.sheetIndex(to) orelse return error.NoSuchItem;
        try @import("graven_sheet").book.moveAcross(m.a(), m.sheets.items, fi, row, col, rows, cols, ti, to_row, to_col);
        try m.syncSheets();
        m.revision += 1;
    }

    /// Renames column `col` (from 0, after the name column) of sheet `id`.
    pub fn renameSheetColumn(m: *Model, id: ObjectId, col: usize, name: []const u8) Error!void {
        const sh = try m.sheetById(id);
        if (sh.readOnly()) return error.Sealed;
        if (col >= sh.columnCount()) return error.NoSuchItem;
        if (std.mem.eql(u8, sh.title(col), name)) return;
        try sh.setTitle(m.a(), col, try m.a().dupe(u8, name));
        try m.syncSheets();
        m.revision += 1;
    }

    /// Sets a cell of sheet `id`'s first row (its titles) by grid column:
    /// 0 is A1 (the names' title), the others the columns' titles.
    pub fn setSheetTitle(m: *Model, id: ObjectId, col: usize, text: []const u8) Error!void {
        const sh = try m.sheetById(id);
        if (sh.readOnly()) return error.Sealed;
        if (col > sh.columnCount()) return error.NoSuchItem;
        if (col > 0) return m.renameSheetColumn(id, col - 1, text);
        try sh.ensureTitles(m.a());
        if (std.mem.eql(u8, sh.gridCell(0, 0), text)) return;
        try sh.setGridCell(m.a(), 0, 0, try m.a().dupe(u8, text));
        m.revision += 1;
    }

    pub fn renameSheet(m: *Model, id: ObjectId, name: []const u8) Error!void {
        (try m.sheetById(id)).name = try m.a().dupe(u8, name);
        m.revision += 1;
    }

    /// Adds a copy of built-in sheet `builtin_id` (`datasheets.builtins`)
    /// to the document, so the file holds what it uses, read-only; one
    /// already copied (of that built-in, unchanged since it is read-only)
    /// is returned instead. Returns its ID.
    pub fn addBuiltinSheet(m: *Model, builtin_id: []const u8) Error!ObjectId {
        for (m.sheets.items) |sh| if (std.mem.eql(u8, sh.builtin, builtin_id)) return sh.id;
        const b = datasheets_.builtin(builtin_id) orelse return error.NoSuchObject;
        const al = m.arena.child_allocator;
        var t = datasheets_.parse(al, b.csv) catch return error.BadValue;
        defer t.deinit(al);
        var sh: LegendSheet = .{
            .id = m.newId(),
            .name = try m.a().dupe(u8, b.name),
            .scope = .none,
            .data = true,
            .builtin = try m.a().dupe(u8, b.id),
            .builtin_version = b.version,
        };
        try m.fillSheet(&sh, &t);
        try sh.sources.append(m.a(), .{ .uri = try std.fmt.allocPrint(m.a(), "graven:sheets/{s}@{d}", .{ b.id, b.version }) });
        _ = try m.adopt("sheets", sh);
        m.revision += 1;
        return sh.id;
    }

    /// Adds a sheet made from `csv` (a header row, its first cell the
    /// names' title, units in brackets: "Pitch [mm]"; then a row per
    /// name): an ordinary data sheet named `name` (made unique), editable,
    /// `source` recorded as where it came from (an extension's file:
    /// `ext:<id>@<version>/<path>`). Returns its ID.
    pub fn addSheetCsv(m: *Model, name: []const u8, csv: []const u8, source: []const u8) Error!ObjectId {
        const al = m.arena.child_allocator;
        var t = datasheets_.parse(al, csv) catch return error.BadValue;
        defer t.deinit(al);
        const base = if (std.mem.trim(u8, name, " ").len > 0) std.mem.trim(u8, name, " ") else "Sheet";
        var unique = try m.a().dupe(u8, base);
        var k: usize = 2;
        while (for (m.sheets.items) |o| {
            if (std.mem.eql(u8, o.name, unique)) break true;
        } else false) : (k += 1) unique = try std.fmt.allocPrint(m.a(), "{s}{d}", .{ base, k });
        var sh: LegendSheet = .{ .id = m.newId(), .name = unique, .scope = .none, .data = true };
        try m.fillSheet(&sh, &t);
        if (source.len > 0) try sh.sources.append(m.a(), .{ .uri = try m.a().dupe(u8, source) });
        _ = try m.adopt("sheets", sh);
        m.revision += 1;
        try m.syncSheets();
        return sh.id;
    }

    /// Adds a colour catalogue of the user's (blueprint "Named colours for
    /// ink and fills", stage 5): an editable data sheet named `name` (made
    /// unique) from `csv` in the catalogues' form ("Name,Colour [colour]",
    /// `palette.toCsv`), so the document holds it whole. Returns its ID.
    pub fn addColourSheet(m: *Model, name: []const u8, csv: []const u8) Error!ObjectId {
        const al = m.arena.child_allocator;
        var t = datasheets_.parse(al, csv) catch return error.BadValue;
        defer t.deinit(al);
        const has_colour = for (t.columns) |c| {
            if (c.measure.kind == .colour) break true;
        } else false;
        if (!has_colour or t.rows.len == 0) return error.BadValue;
        // Its name as given (a palette's own, "PLA filaments"), numbered
        // when a sheet has it.
        const base = if (std.mem.trim(u8, name, " ").len > 0) std.mem.trim(u8, name, " ") else "Colours";
        var unique = try m.a().dupe(u8, base);
        var k: usize = 2;
        while (for (m.sheets.items) |o| {
            if (std.mem.eql(u8, o.name, unique)) break true;
        } else false) : (k += 1) unique = try std.fmt.allocPrint(m.a(), "{s}{d}", .{ base, k });
        var sh: LegendSheet = .{ .id = m.newId(), .name = unique, .scope = .none, .data = true };
        try m.fillSheet(&sh, &t);
        _ = try m.adopt("sheets", sh);
        m.revision += 1;
        return sh.id;
    }

    /// A new data sheet named `name` with sheet `id`'s columns, measures
    /// and rows: an editable copy (of a built-in, or of any sheet).
    /// Returns its ID.
    pub fn copySheet(m: *Model, id: ObjectId, name: []const u8) Error!ObjectId {
        const from = m.sheets.items[m.sheetIndex(id) orelse return error.NoSuchObject].*;
        var sh: LegendSheet = .{ .id = m.newId(), .name = try m.a().dupe(u8, name), .scope = from.scope, .texts = from.texts, .data = from.data, .shown = from.shown };
        // Whole cells: all they hold. Its rows, columns and contents get
        // new IDs: a copy is new.
        for (from.grid.items) |_| try sh.grid.append(m.a(), .{});
        sh.width = from.width;
        sh.cells = from.cells.copy(m.a()) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };
        // Formulas parsed again from their text in the copy: what they
        // name on their own sheet is then the copy's (Excel).
        var it = sh.cells.content.valueIterator();
        while (it.next()) |c| if (c.formula()) |f| {
            f.forget();
            f.printed = "";
        };
        try sh.formats.appendSlice(m.a(), from.formats.items);
        for (from.sources.items) |src| try sh.sources.append(m.a(), src);
        try sh.style.props.appendSlice(m.a(), from.style.props.items);
        _ = try m.adopt("sheets", sh);
        m.revision += 1;
        try m.syncSheets();
        return sh.id;
    }

    /// Sets what column `col` (from 0) of sheet `id` holds: markup, or a
    /// measurement in a unit. The cells stay as written; a bare number in
    /// one is read in the new unit.
    pub fn setSheetColumnMeasure(m: *Model, id: ObjectId, col: usize, measure: ColumnMeasure) Error!void {
        const sh = try m.sheetById(id);
        if (sh.readOnly()) return error.Sealed;
        if (col >= sh.columnCount()) return error.NoSuchItem;
        // A title naming the old unit ("Pitch (mm)") names the new one.
        const old = sh.measure(col);
        const t = sh.title(col);
        if (unitTitled(t, old)) |base| try sh.setTitle(m.a(), col, try titleWithUnit(m.a(), base, measure));
        try sh.setFormat(m.a(), col, measure);
        m.revision += 1;
    }

    /// The row of sheet `id` named `name`, or null.
    pub fn sheetRowNamed(m: *const Model, id: ObjectId, name: []const u8) ?usize {
        const sh = m.sheetToRead(id) orelse return null;
        for (0..sh.dataRows().len) |i| if (std.mem.eql(u8, sh.key(i), name)) return i;
        return null;
    }

    /// The column of sheet `id` named `name` (from 0, after the name
    /// column), or null.
    pub fn sheetColumnNamed(m: *const Model, id: ObjectId, name: []const u8) ?usize {
        const sh = m.sheetToRead(id) orelse return null;
        for (0..sh.columnCount()) |i| if (LegendSheet.titleIs(sh.title(i), name)) return i;
        return null;
    }

    /// The value of sheet `id`'s cell at `row`, column `col` (from 0,
    /// after the name column), in base units (mm, degrees; a number as
    /// it is); null for an empty cell, a markup column, or a cell that is
    /// not a measurement.
    pub fn sheetValue(m: *const Model, id: ObjectId, row: usize, col: usize) ?f64 {
        const sh = m.sheets.items[m.sheetIndex(id) orelse return null];
        if (row >= sh.dataRows().len) return null;
        if (sh.covered(row + 1, col + 1)) return null;
        const text = sh.dataCell(row, col);
        if (sheet_calc_.isFormula(text) and col < sh.columnCount()) {
            var buf: [64]u8 = undefined;
            return switch (sheet_calc_.resultOf(m.sheets.items, m.sheetCalc(), m.sheetIndex(id).?, row + 1, col + 1, &buf)) {
                .value => |v| switch (v) {
                    .num, .len, .ang => |x| if (std.math.isFinite(x)) x else null,
                    .bool => |t| if (t) 1 else 0,
                    else => null,
                },
                .fault => null,
            };
        }
        return sh.measure(col).value(text);
    }

    /// A formula cell's result as its sheet shows it (a number in its
    /// column's unit, or an error's label); null for a cell that is not
    /// a formula. By grid row and column (A1 = 0, 0).
    /// The value an array beside it spilled into an empty cell, as shown
    /// (null: none).
    pub fn sheetSpillShown(m: *const Model, sheet_index: usize, row: usize, col: usize, buf: []u8) ?[]const u8 {
        const c = m.sheetCalc() orelse return null;
        const v = c.spilledAt(.{ .s = @intCast(sheet_index), .r = @intCast(row), .c = @intCast(col) }) orelse return null;
        return sheet_calc_.showValue(m.sheets.items, sheet_index, col, v, buf);
    }

    pub fn sheetFormulaShown(m: *const Model, sheet_index: usize, row: usize, col: usize, buf: []u8) ?[]const u8 {
        const sh = m.sheets.items[sheet_index];
        if (!sh.valueCell(row, col) or !sheet_calc_.isFormula(sh.gridCell(row, col))) return null;
        return sheet_calc_.shown(m.sheets.items, m.sheetCalc(), sheet_index, row, col, buf);
    }

    /// The sheets' formula program (null before the first sync).
    pub fn sheetCalc(m: *const Model) ?*sheet_calc_.Calc {
        const r = m.sheet_react orelse return null;
        return r.calc;
    }

    /// Brings the sheets' formula program up to date: made again when
    /// sheets, rows or columns changed, else only edited cells taken and
    /// what reads them run.
    fn syncSheetCalc(m: *Model) Error!void {
        try sheet_calc_.growForFormulas(m.sheets.items, m.a());
        for (m.sheets.items) |sh| try sh.ensureTracks(m.a());
        const shape = sheet_calc_.Calc.shapeOf(m.sheets.items);
        // Made again when the shape changed, or when the model was moved
        // (undo's rebuild, opening a file): the calc's allocator points
        // into the model it was made in.
        const stale = if (m.sheetCalc()) |c| c.shape != shape or c.a.ptr != m.a().ptr else true;
        // The runtime goes with its calc: both made again.
        if (stale) m.sheet_react = try sheet_react_.Runtime.make(m.a(), try sheet_calc_.Calc.make(m.a(), m.sheets.items));
        // One transaction: each sheet's edits set, its step run if need be.
        try m.sheet_react.?.sync(m.sheets.items, m.a());
        // Arrays spilling past a sheet's grid: grown for them, and
        // synced again (once: the calc made again for the new shape).
        if (m.sheetCalc().?.grow.items.len > 0 and !spill_growing) {
            for (m.sheetCalc().?.grow.items) |pl| try m.sheets.items[pl.s].growTo(m.a(), pl.r, pl.c);
            m.sheetCalc().?.grow.clearRetainingCapacity();
            spill_growing = true;
            defer spill_growing = false;
            return m.syncSheetCalc();
        }
        const al = m.arena.child_allocator;
        const formulas = try al.alloc(*sheet_model_.Formula, m.bindings.items.len);
        defer al.free(formulas);
        for (m.bindings.items, formulas) |*b, *f| f.* = &b.formula;
        try m.sheetCalc().?.bind(formulas, m.a());
    }

    // Bindings -----------------------------------------------------------

    /// Binds parameter `param` of object `object` in sketch `index` to
    /// expression `text` (a leading `=` optional): it replaces any binding
    /// the parameter had, and its value is applied at once. Refused
    /// (`BadValue`) when the expression cannot be read or has no number.
    pub fn bindParam(m: *Model, index: usize, object: u32, param: u32, text: []const u8) Error!ObjectId {
        const it = try m.sketchAt(index);
        const g = it.sketch.groups.get(object) catch return error.NoSuchObject;
        if (g.param(param) == null) return error.NoSuchItem;
        return m.bindTo(.{ .param = .{ .sketch = it.id, .object = object, .param = param } }, text);
    }

    /// Binds prototype `prototype`'s track `track` (a slot of every tile
    /// made from it) to expression `text`, evaluated per tile with `n` its
    /// sequence number; it replaces the track's taking its text from a
    /// sheet by number (`TileTrack.sequence`), if it did.
    pub fn bindSlot(m: *Model, prototype: PrototypeId, track: ObjectId, text: []const u8) Error!ObjectId {
        const pi = m.protoIndex(prototype) orelse return error.NoSuchPrototype;
        const tt = for (m.prototypes.items[pi].tracks) |*x| {
            if (x.id == track) break x;
        } else return error.NoSuchTrack;
        if (tt.sequence != null) {
            const list = try m.a().dupe(TileTrack, m.prototypes.items[pi].tracks);
            for (list) |*x| if (x.id == track) {
                x.sequence = null;
            };
            m.prototypes.items[pi].tracks = list;
        }
        return m.bindTo(.{ .slot = .{ .prototype = prototype, .track = track } }, text);
    }

    /// Whether dial `d` of the sketch with ID `sketch` has labels: from a
    /// sheet's column or an expression.
    pub fn dialHasLabels(m: *const Model, sketch: ObjectId, d: SketchDial) bool {
        return d.sheet != .none or m.bindingOf(.{ .dial = .{ .sketch = sketch, .object = d.object } }) != null;
    }

    /// Dial `object` of sketch `index` labelled by expression `text`, per
    /// label, `n` its number from 1 (`=n * 10`, `=INDEX(Clock.B:B, n +
    /// 1)`), in style `style`, each label's track `pitch` by `length` mm;
    /// it replaces labels from a sheet's column.
    pub fn bindDial(m: *Model, index: usize, object: u32, text: []const u8, style: StyleId, pitch: f64, length: f64) Error!ObjectId {
        _ = try m.setDialLabels(index, object, .none, 0, style, pitch, length);
        return m.bindTo(.{ .dial = .{ .sketch = m.sketches.items[index].id, .object = object } }, text);
    }

    /// Tile `tile`'s slot `track` from expression `text` (over its
    /// prototype's binding, if any).
    pub fn bindTileSlot(m: *Model, which: TileId, track: ObjectId, text: []const u8) Error!ObjectId {
        if (m.tileIndex(which) == null) return error.NoSuchTile;
        if (m.tileTrackOf(which, track) == null) return error.NoSuchTrack;
        return m.bindTo(.{ .tile_slot = .{ .tile = which, .track = track } }, text);
    }

    /// Track `track`'s text (a caption's base) from expression `text`.
    pub fn bindTrack(m: *Model, track: ObjectId, text: []const u8) Error!ObjectId {
        if (m.trackById(track) == null) return error.NoSuchObject;
        return m.bindTo(.{ .track = track }, text);
    }

    /// Takes binding `target` off: what it set stays as it is.
    pub fn unbind(m: *Model, target: BindTarget) Error!void {
        const k = m.bindingOf(target) orelse return error.NoSuchItem;
        _ = m.bindings.orderedRemove(k);
        m.revision += 1;
        try m.syncSheets();
        try m.syncDials();
    }

    /// Takes the binding off prototype `prototype`'s track `track`: its
    /// tiles keep what they show.
    pub fn unbindSlot(m: *Model, prototype: PrototypeId, track: ObjectId) Error!void {
        const k = m.bindingOf(.{ .slot = .{ .prototype = prototype, .track = track } }) orelse return error.NoSuchItem;
        _ = m.bindings.orderedRemove(k);
        m.revision += 1;
        try m.syncSheets();
    }

    /// Binds `target` to expression `text` (a leading `=` optional),
    /// replacing any binding it had. Refused (`BadValue`) when the
    /// expression cannot be read, or (but for a slot, which is evaluated
    /// per tile) gives no number.
    pub fn bindTo(m: *Model, target: BindTarget, text: []const u8) Error!ObjectId {
        const t = std.mem.trim(u8, text, " ");
        if (t.len == 0 or (t.len == 1 and t[0] == '=')) return error.BadValue;
        const full = if (t[0] == '=') try m.a().dupe(u8, t) else try std.fmt.allocPrint(m.a(), "={s}", .{t});
        const k = m.bindingOf(target) orelse blk: {
            try m.bindings.append(m.a(), .{ .id = m.newId(), .target = target });
            break :blk m.bindings.items.len - 1;
        };
        const was = m.bindings.items[k];
        m.bindings.items[k].formula = .{ .source = full };
        m.bindings.items[k].applied = null;
        m.revision += 1;
        try m.syncSheets();
        const now = m.bindingOf(target).?;
        const bad = switch (target) {
            .param => m.bindingValue(now) == null,
            else => m.bindingFault(now) != null,
        };
        if (bad) {
            // Put back as it was.
            const at = m.bindingOf(target).?;
            if (was.formula.source.len > 0) m.bindings.items[at] = was else _ = m.bindings.orderedRemove(at);
            try m.syncSheets();
            return error.BadValue;
        }
        return m.bindings.items[m.bindingOf(target).?].id;
    }

    /// Takes the binding off parameter `param` of object `object` in
    /// sketch `index`: the parameter keeps its value.
    pub fn unbindParam(m: *Model, index: usize, object: u32, param: u32) Error!void {
        const it = try m.sketchAt(index);
        const k = m.bindingOf(.{ .param = .{ .sketch = it.id, .object = object, .param = param } }) orelse return error.NoSuchItem;
        _ = m.bindings.orderedRemove(k);
        m.revision += 1;
        try m.syncSheets();
    }

    /// The binding setting `target`, by its place in `bindings`.
    pub fn bindingOf(m: *const Model, target: BindTarget) ?usize {
        for (m.bindings.items, 0..) |b, k| if (b.target.eql(target)) return k;
        return null;
    }

    /// Binding `k`'s value as last evaluated, base units (mm, degrees; a
    /// number as it is); null when it has none (a fault, text).
    pub fn bindingValue(m: *const Model, k: usize) ?f64 {
        const c = m.sheetCalc() orelse return null;
        const v = c.boundValue(k) orelse return null;
        return v.number();
    }

    /// The one cell binding `k`'s expression names, when it is that
    /// reference alone: its sheet and grid place (A1 = 0, 0).
    /// Typing on what it drives edits that cell (Mnemopyx, 2026-12-14).
    pub fn boundCell(m: *const Model, k: usize) ?BoundCell {
        const c = m.sheetCalc() orelse return null;
        if (k >= m.bindings.items.len) return null;
        const pl = c.onlyCell(&m.bindings.items[k].formula) orelse return null;
        return .{ .sheet = m.sheets.items[pl.s].id, .row = pl.r, .col = pl.c };
    }

    pub const BoundCell = struct { sheet: ObjectId, row: u32, col: u32 };

    /// The binding driving tile `tile_id`'s slot `track`: the tile's own,
    /// else its prototype's (front, then back).
    pub fn slotBinding(m: *const Model, tile_id: TileId, track: ObjectId) ?usize {
        if (m.bindingOf(.{ .tile_slot = .{ .tile = tile_id, .track = track } })) |k| return k;
        if (m.tileIndex(tile_id) == null) return null;
        if (m.bindingOf(.{ .slot = .{ .prototype = m.prototypeOf(tile_id).id, .track = track } })) |k| return k;
        if (m.backOf(tile_id)) |bp| if (m.bindingOf(.{ .slot = .{ .prototype = bp.id, .track = track } })) |k| return k;
        return null;
    }

    /// The one cell typing on tile `tile_id`'s slot `track` edits, if an
    /// expression drives it and names one cell alone.
    pub fn slotCell(m: *const Model, tile_id: TileId, track: ObjectId) ?BoundCell {
        return m.boundCell(m.slotBinding(tile_id, track) orelse return null);
    }

    /// Typed `text` into what binding `k` drives: into the one cell its
    /// expression names; `Sealed` when the expression is more than one
    /// cell.
    fn typeIntoBound(m: *Model, k: usize, text: []const u8) Error!void {
        const bc = m.boundCell(k) orelse return error.Sealed;
        return m.applySheetBlock(bc.sheet, &.{.{ .cell = .{ .row = bc.row, .col = bc.col, .text = try m.a().dupe(u8, text) } }});
    }

    /// Binding `k`'s fault, if its expression cannot be read or run.
    pub fn bindingFault(m: *const Model, k: usize) ?[]const u8 {
        const c = m.sheetCalc() orelse return null;
        if (k >= c.bound.items.len) return null;
        return c.bound.items[k].fault;
    }

    /// Applies each binding's value where it changed; one whose object
    /// or parameter is gone is dropped. Run in `syncSheets`.
    fn syncBindings(m: *Model) Error!void {
        var k: usize = 0;
        // The calc's place for each: in step with `bindings` until one is
        // dropped (then at the next sync).
        var dropped: usize = 0;
        while (k < m.bindings.items.len) {
            const b = m.bindings.items[k];
            switch (b.target) {
                .param => |p| {
                    const si = m.sketchIndex(p.sketch);
                    const gone = if (si) |i| (if (m.sketches.items[i].sketch.groups.get(p.object)) |g| g.param(p.param) == null else |_| true) else true;
                    if (gone) {
                        _ = m.bindings.orderedRemove(k);
                        m.revision += 1;
                        dropped += 1;
                        continue;
                    }
                    if (m.bindingValue(k + dropped)) |v| if (b.applied == null or b.applied.? != v) {
                        m.bindings.items[k].applied = v;
                        _ = m.editSketch(si.?, .{ .param_apply = .{ .object = p.object, .param = p.param, .value = v } }) catch {};
                        m.revision += 1;
                    };
                },
                .track => |id| {
                    const tr = m.trackById(id) orelse {
                        _ = m.bindings.orderedRemove(k);
                        m.revision += 1;
                        dropped += 1;
                        continue;
                    };
                    const r = &m.regionsIn(tr.parent)[tr.region];
                    const al = m.arena.child_allocator;
                    if (m.flowIndex(r.flow)) |fi| if (try m.boundText(al, k + dropped, null)) |text| {
                        defer al.free(text);
                        const f = m.flows.items[fi];
                        const now = try itemsText(al, f.items.items);
                        defer al.free(now);
                        // Typed in the track since it was written: into
                        // the one cell its expression names, if it is the
                        // document's own (a workbook's is edited there).
                        if (r.sheet_copy) |last| if (!std.mem.eql(u8, now, last)) {
                            if (m.boundCell(k + dropped)) |bc| if (m.sheetIndex(bc.sheet)) |si| {
                                try m.sheets.items[si].setGridCell(m.a(), bc.row, bc.col, try m.a().dupe(u8, now));
                                r.sheet_copy = try m.a().dupe(u8, now);
                                m.revision += 1;
                                k += 1;
                                continue;
                            };
                        };
                        if (!std.mem.eql(u8, now, text)) {
                            try m.setItemsText(&f.items, if (r.style) |st| st else f.style, text);
                            m.revision += 1;
                        }
                        if (r.sheet_copy == null or !std.mem.eql(u8, r.sheet_copy.?, text)) r.sheet_copy = try m.a().dupe(u8, text);
                    };
                },
                .tile_slot => |ts| {
                    if (m.tileIndex(ts.tile) == null or m.tileTrackOf(ts.tile, ts.track) == null) {
                        _ = m.bindings.orderedRemove(k);
                        m.revision += 1;
                        dropped += 1;
                        continue;
                    }
                    const al = m.arena.child_allocator;
                    const n: ?u32 = if (m.tileSequence(ts.tile)) |sq| sq.n else null;
                    if (try m.boundText(al, k + dropped, n)) |text| {
                        defer al.free(text);
                        const now = try m.tileTrackText(al, ts.tile, ts.track);
                        defer al.free(now);
                        if (!std.mem.eql(u8, now, text)) try m.writeDrivenSlot(ts.tile, ts.track, text);
                    }
                },
                .dial => |dl| {
                    // Written per label (`syncDials`).
                    const si = m.sketchIndex(dl.sketch);
                    const there = if (si) |i| m.dialOf(i, dl.object) != null else false;
                    if (!there) {
                        _ = m.bindings.orderedRemove(k);
                        m.revision += 1;
                        dropped += 1;
                        continue;
                    }
                },
                .slot => |sl| {
                    // Written per tile with the sequence numbers
                    // (`syncSequenceSlots`).
                    const pi = m.protoIndex(sl.prototype);
                    const there = if (pi) |i| for (m.prototypes.items[i].tracks) |x| {
                        if (x.id == sl.track) break true;
                    } else false else false;
                    if (!there) {
                        _ = m.bindings.orderedRemove(k);
                        m.revision += 1;
                        dropped += 1;
                        continue;
                    }
                },
            }
            k += 1;
        }
    }

    /// Dotted names of sheets' cells (`graven_sheet`'s `names`).
    pub const namePartIs = sheet_model_.namePartIs;
    pub const titlePartIs = sheet_model_.titlePartIs;

    /// The sheet cell a dotted name `sheet.row.column` names, or null.
    pub fn cellNamed(m: *const Model, name: []const u8) ?sheet_model_.CellName {
        return sheet_model_.cellNamed(m.sheets.items, name);
    }

    /// The value of the cell dotted name `name` names, in base units.
    pub fn cellValueNamed(m: *const Model, name: []const u8) ?f64 {
        const c = m.cellNamed(name) orelse return null;
        return m.sheetValue(c.sheet, c.row, c.col);
    }

    /// Whether dotted name `name` names a cell of this document's sheets.
    pub fn namesCell(m: *const Model, name: []const u8) bool {
        return m.cellNamed(name) != null;
    }

    /// Sheet cells as values outside an expression table
    /// (`zparades_constraint.exprs.Outside`): a name found is kept by its
    /// handle, its value read from the document when asked.
    pub const CellOutside = struct {
        m: *const Model,
        a: Allocator,
        names: std.ArrayList([]const u8) = .empty,

        pub fn deinit(c: *CellOutside) void {
            c.names.deinit(c.a);
        }

        pub fn outside(c: *CellOutside) exprs_.Outside {
            return .{ .ctx = c, .find = find, .value = value };
        }

        fn find(ctx: ?*const anyopaque, name: []const u8) ?u32 {
            const c: *CellOutside = @ptrCast(@alignCast(@constCast(ctx.?)));
            if (!c.m.namesCell(name)) return null;
            for (c.names.items, 0..) |n, i| if (std.mem.eql(u8, n, name)) return @intCast(i);
            c.names.append(c.a, name) catch return null;
            return @intCast(c.names.items.len - 1);
        }

        fn value(ctx: ?*const anyopaque, h: u32) ?f64 {
            const c: *const CellOutside = @ptrCast(@alignCast(ctx.?));
            if (h >= c.names.items.len) return null;
            return c.m.cellValueNamed(c.names.items[h]);
        }
    };

    /// Gives each sketch the values of the sheet cells its expressions
    /// name (`sheet.row.column`); a sketch whose values changed is solved
    /// again, its panels and figures following. Run in `syncSheets`.
    fn syncSketchCells(m: *Model) Error!void {
        const gpa = m.arena.child_allocator;
        for (m.sketches.items) |it| {
            const sk = &it.sketch;
            const used = try sk.outsideNames(gpa);
            defer gpa.free(used);
            if (used.len == 0 and sk.outside.items.len == 0) continue;
            var same = used.len == sk.outside.items.len;
            if (same) for (used, sk.outside.items) |n, o| {
                const v = m.cellValueNamed(n) orelse std.math.nan(f64);
                if (!std.mem.eql(u8, n, o.name) or !(v == o.value or (std.math.isNan(v) and std.math.isNan(o.value)))) {
                    same = false;
                    break;
                }
            };
            if (same) continue;
            // Every name kept in order; one with no cell as NaN (unknown
            // to the sketch), so an unchanged miss counts as the same.
            sk.outside.clearRetainingCapacity();
            for (used) |n| try sk.outside.append(m.a(), .{ .name = try m.a().dupe(u8, n), .value = m.cellValueNamed(n) orelse std.math.nan(f64) });
            it.version +%= 1;
            _ = sk.solve(gpa) catch {};
            for (m.panels.items, 0..) |pn, pi| if (pn.sketch == it.id) m.syncSketchPanel(pi) catch {};
            m.syncSketchFigures(it.id) catch {};
            m.revision += 1;
        }
    }

    /// Links parameter `param` of library object `object` in sketch
    /// `index` to sheet `sheet`'s cell at row `row`, column `column` (by
    /// name): the cell's value is applied now (refused, nothing linked,
    /// when the shape or a dimension will not take it) and again whenever
    /// it changes. A link the parameter had is replaced. Returns its ID.
    pub fn linkParam(m: *Model, index: usize, object: u32, param: u32, sheet: ObjectId, row: []const u8, column: []const u8) Error!ObjectId {
        const it = try m.sketchAt(index);
        const g = it.sketch.groups.get(object) catch return error.NoSuchObject;
        if (g.param(param) == null) return error.NoSuchItem;
        const r = m.sheetRowNamed(sheet, row) orelse return error.NoSuchRow;
        const c = m.sheetColumnNamed(sheet, column) orelse return error.NoSuchItem;
        const v = m.sheetValue(sheet, r, c) orelse return error.BadValue;
        _ = try m.editSketch(index, .{ .param_apply = .{ .object = object, .param = param, .value = v } });
        const link: ParamLink = .{
            .id = m.newId(),
            .sketch = it.id,
            .object = object,
            .param = param,
            .sheet = sheet,
            .row = try m.a().dupe(u8, row),
            .column = try m.a().dupe(u8, column),
            .applied = v,
        };
        if (m.paramLinkIndex(it.id, object, param)) |k| {
            m.param_links.items[k] = link;
        } else try m.param_links.append(m.a(), link);
        m.revision += 1;
        return link.id;
    }

    /// Removes the link of parameter `param` of object `object` in sketch
    /// `index`: the geometry stays as it is.
    pub fn unlinkParam(m: *Model, index: usize, object: u32, param: u32) Error!void {
        const it = try m.sketchAt(index);
        const k = m.paramLinkIndex(it.id, object, param) orelse return error.NoSuchItem;
        _ = m.param_links.orderedRemove(k);
        m.revision += 1;
    }

    /// The link of parameter `param` of object `object` in the sketch
    /// with ID `sketch`, by its place in `param_links`.
    pub fn paramLinkIndex(m: *const Model, sketch: ObjectId, object: u32, param: u32) ?usize {
        for (m.param_links.items, 0..) |l, k| if (l.sketch == sketch and l.object == object and l.param == param) return k;
        return null;
    }

    /// The value link `l`'s cell holds now, base units; null when its
    /// sheet, row or column is gone or the cell is not a value.
    pub fn paramLinkValue(m: *const Model, l: ParamLink) ?f64 {
        const r = m.sheetRowNamed(l.sheet, l.row) orelse return null;
        const c = m.sheetColumnNamed(l.sheet, l.column) orelse return null;
        return m.sheetValue(l.sheet, r, c);
    }

    /// How link `l` stands: its parameter measuring its cell's value, off
    /// it, or the cell gone.
    pub fn paramLinkState(m: *const Model, l: ParamLink) ParamLinkState {
        const v = m.paramLinkValue(l) orelse return .no_value;
        const si = m.sketchIndex(l.sketch) orelse return .no_value;
        const now = sketch_.library.value(&m.sketches.items[si].sketch, l.object, l.param) catch return .no_value;
        return if (@abs(now - v) <= 1e-9 * @max(1, @abs(v))) .holds else .differs;
    }

    /// Keeps the parameter links: a link whose object or parameter is gone
    /// (removed, exploded) is dropped; one whose cell's value changed
    /// since it was applied is applied again (when the shape refuses,
    /// it is left differing). Run in `syncSheets`.
    fn syncParamLinks(m: *Model) Error!void {
        var k: usize = 0;
        while (k < m.param_links.items.len) {
            const l = m.param_links.items[k];
            const si = m.sketchIndex(l.sketch) orelse {
                _ = m.param_links.orderedRemove(k);
                m.revision += 1;
                continue;
            };
            const gone = if (m.sketches.items[si].sketch.groups.get(l.object)) |g| g.param(l.param) == null else |_| true;
            if (gone) {
                _ = m.param_links.orderedRemove(k);
                m.revision += 1;
                continue;
            }
            if (m.paramLinkValue(l)) |v| if (l.applied == null or l.applied.? != v) {
                m.param_links.items[k].applied = v;
                _ = m.editSketch(si, .{ .param_apply = .{ .object = l.object, .param = l.param, .value = v } }) catch {};
                m.revision += 1;
            };
            k += 1;
        }
    }

    /// Removes sheet `id`: the slots it drove keep what they hold.
    pub fn removeSheet(m: *Model, id: ObjectId) Error!void {
        _ = m.sheets.orderedRemove(m.sheetIndex(id) orelse return error.NoSuchObject);
        try m.syncSheets();
        m.revision += 1;
    }

    /// Records that sheet `id` was filled from `src`.
    pub fn addSheetSource(m: *Model, id: ObjectId, src: FlowSource) Error!void {
        const sh = try m.sheetById(id);
        try sh.sources.append(m.a(), .{ .uri = try m.a().dupe(u8, src.uri), .sha256 = try m.a().dupe(u8, src.sha256), .imported = src.imported });
        m.revision += 1;
    }

    /// Renames tile `id` (its designator), which must stay unique.
    pub fn renameTile(m: *Model, id: TileId, designator: []const u8) Error!void {
        if (m.tileIndex(id) == null) return error.NoSuchTile;
        if (designator.len == 0) return error.BadValue;
        if (m.findTile(designator)) |other| if (other != id) return error.DuplicateDesignator;
        m.tile(id).designator = try m.a().dupe(u8, designator);
        m.revision += 1;
    }

    /// What is wrong with sheet `id`, cell by cell: rows whose name is no
    /// key in its scope, and columns no key there (or beside one) has a
    /// slot for. Into `rows` and `cols` (indices).
    pub fn sheetProblems(m: *const Model, al: Allocator, id: ObjectId, rows: *std.ArrayList(usize), cols: *std.ArrayList(usize)) Allocator.Error!void {
        const si = m.sheetIndex(id) orelse return;
        const sh = m.sheets.items[si];
        // Reference columns: a cell naming nothing of its kind.
        for (0..sh.columnCount()) |ci| {
            if (sh.measure(ci).kind != .reference) continue;
            for (0..sh.dataRows().len) |ri| if (m.cellBroken(si, ri, ci)) {
                try cols.append(al, ci);
                break;
            };
        }
        if (sh.build) |b| {
            // A build sheet: columns that are neither its quantity, its
            // prototype column, nor a slot (track, colour slot, picture) of
            // any prototype its rows make; its rows name their own pieces.
            if (m.protoIndex(b.prototype) == null) return;
            var protos: std.ArrayList(PrototypeId) = .empty;
            defer protos.deinit(al);
            try protos.append(al, b.prototype);
            for (sh.dataRows(), 0..) |_, ri| {
                const pr = m.rowPrototype(si, ri);
                if (std.mem.indexOfScalar(PrototypeId, protos.items, pr) == null) try protos.append(al, pr);
            }
            for (0..sh.columnCount()) |ci| { const c = sh.titleCell(ci);
                if (std.mem.eql(u8, c.text(), b.quantity)) continue;
                const cm = sh.measure(ci);
                if (cm.kind == .reference and cm.of == .prototype) continue;
                const used = for (protos.items) |pid| {
                    if (protoUses(m.proto(pid).*, c.text())) break true;
                } else false;
                if (!used) try cols.append(al, ci);
            }
            return;
        }
        if (sh.data) {
            // A data sheet: columns of measurements whose cells do not
            // read as one; its rows stand on their own.
            for (0..sh.columnCount()) |ci| {
                const cm = sh.measure(ci);
                if (cm.kind == .markup) continue;
                for (0..sh.dataRows().len) |ri| {
                    const text = sh.dataCell(ri, ci);
                    if (!cm.accepts(text)) {
                        try cols.append(al, ci);
                        break;
                    }
                }
            }
            return;
        }
        if (sh.texts) {
            // A text sheet: rows naming no text holder; its columns are
            // languages, none unused.
            for (0..sh.dataRows().len) |ri| {
                if (try m.sheetRowLink(al, sh, ri) == null) try rows.append(al, ri);
            }
            return;
        }
        var near: std.ArrayList(TileId) = .empty;
        defer near.deinit(al);
        var used = try al.alloc(bool, sh.columnCount());
        defer al.free(used);
        @memset(used, false);
        for (0..sh.dataRows().len) |ri| {
            const key = (try m.sheetRowLink(al, sh, ri)) orelse {
                try rows.append(al, ri);
                continue;
            };
            near.clearRetainingCapacity();
            try m.companions(al, key, &near);
            for (0..sh.columnCount()) |ci| for (near.items) |t| if (m.tileTrackNamed(t, sh.title(ci)) != null) {
                used[ci] = true;
            };
        }
        for (used, 0..) |u, ci| if (!u) try cols.append(al, ci);
    }

    fn dupeParams(m: *Model, params: []const TileParam) Allocator.Error![]const TileParam {
        const out = try m.a().alloc(TileParam, params.len);
        for (params, out) |p, *o| o.* = .{ .name = try m.a().dupe(u8, p.name), .value = p.value };
        return out;
    }

    /// Adds a ready-made shape sketch to the document's sketches (no view
    /// of it is placed), unless there is one made as `kind` already;
    /// returns its index. It is fully constrained,
    /// centred on its origin, and sized by its parameters: `w` and `h` (a
    /// circle's diameter is `w`), and a rounded rectangle's `r`.
    pub fn addShapeSketch(m: *Model, kind: ShapeSketch) Error!usize {
        // One of each is enough: the one there is, if any.
        for (m.sketches.items, 0..) |item, i| if (item.shape == kind) return i;
        const name: []const u8 = switch (kind) {
            .circle => "Circle",
            .rectangle => "Rectangle",
            .rounded_rectangle => "RoundedRectangle",
            .slot => "Slot",
            .hexagon => "Hexagon",
        };
        var sk = try sketch_.Sketch.init(m.a());
        try buildShape(m.a(), m.arena.child_allocator, &sk, kind);
        const id = m.newId();
        _ = try m.adopt("sketches", .{ .id = id, .sketch = sk, .shape = kind });
        try m.nameItem(m.sketches.items[m.sketches.items.len - 1], name);
        m.revision += 1;
        return m.sketches.items.len - 1;
    }

    /// Sets how panel `panel` is made (see `Fab`); a copy is kept.
    pub fn setPanelFab(m: *Model, panel: usize, fab: Fab) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        if (!(fab.thickness > 0)) return error.BadSize;
        if (fab.process != .none and m.processIndex(fab.process) == null) return error.NoSuchObject;
        const layers = try m.a().alloc(FabLayer, fab.layers.len);
        for (fab.layers, layers) |l, *o| {
            if (l.depth) |d| if (!(d > 0)) return error.BadSize;
            o.* = l;
            o.name = try m.a().dupe(u8, l.name);
            o.source = switch (l.source) {
                .text => |t| .{ .text = try m.a().dupe(u8, t) },
                .ink => |t| .{ .ink = try m.a().dupe(u8, t) },
                .fills => |t| .{ .fills = try m.a().dupe(u8, t) },
                else => l.source,
            };
            o.op = switch (l.op) {
                .add => |c| .{ .add = .{ .name = try m.a().dupe(u8, c.name), .color = c.color } },
                .inlay => |c| .{ .inlay = .{ .name = try m.a().dupe(u8, c.name), .color = c.color } },
                .subtract => .subtract,
            };
        }
        const edges = try m.a().alloc(FabEdges, fab.edges.len);
        for (fab.edges, edges) |e, *o| {
            if (!(e.size > 0)) return error.BadSize;
            o.* = e;
            o.name = try m.a().dupe(u8, e.name);
        }
        m.panels.items[panel].fab = .{ .thickness = fab.thickness, .layers = layers, .edges = edges, .process = fab.process };
        m.revision += 1;
    }

    pub fn setPanelIslands(m: *Model, panel: usize, on: bool) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        m.panels.items[panel].islands = on;
        try m.syncSketchPanel(panel);
        m.revision += 1;
    }

    const SketchEdge = struct { art: PanelArt, min: geom.Point, w: f64, h: f64 };

    /// A sketch's outlines as a panel's edge: its closed profiles, the
    /// outermost first, as one outline whose even-odd fill is the cut by
    /// nesting (without `islands`, only the outermost and the holes in it),
    /// moved so the outermost's box starts at (0, 0). Null unless there is
    /// exactly one outermost outline. A `drawn` sketch (one with a drawing)
    /// gives only its outermost: its holes are its cutout fills, so a ring
    /// it inks is not cut.
    fn sketchEdge(m: *Model, sk: *const sketch_.Sketch, islands: bool, drawn: bool) Error!?SketchEdge {
        var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
        defer scratch.deinit();
        const sa = scratch.allocator();
        const prof = try sk.profiles(sa);
        if (prof.wires.len == 0) return null;
        // Each outline's depth: how many others contain it.
        const depth = try sa.alloc(usize, prof.wires.len);
        for (prof.wires, depth, 0..) |c, *dp, i| {
            dp.* = 0;
            const q = c.segments[0].at(0.5);
            for (prof.wires, 0..) |o, k| {
                if (k == i) continue;
                if (art_.contains(.{ .wires = &.{o} }, q)) dp.* += 1;
            }
        }
        var outer: ?usize = null;
        for (depth, 0..) |dp, i| if (dp == 0) {
            if (outer != null) return null;
            outer = i;
        };
        const oi = outer orelse return null;
        const b = prof.wires[oi].bounds();
        const move = geom.Affine.translate(-b.x0, -b.y0);
        var kept: std.ArrayList(geom.Wire) = .empty;
        for (prof.wires, depth, 0..) |c, dp, i| {
            if (i != oi and (drawn or (dp != 0 and !(islands or dp == 1)))) continue;
            const segs = try m.a().alloc(geom.Segment, c.segments.len);
            for (c.segments, segs) |sg, *o| o.* = sg.transformed(move);
            const item: geom.Wire = .{ .segments = segs };
            if (i == oi) try kept.insert(m.a(), 0, item) else try kept.append(m.a(), item);
        }
        const shapes = try m.a().alloc(art_.Shape, 1);
        shapes[0] = .{ .name = "edge", .outline = .{ .wires = kept.items }, .paint = .{} };
        return .{
            .art = .{ .name = "edge", .at = .{ .x = 0, .y = 0 }, .shapes = shapes },
            .min = .{ .x = b.x0, .y = b.y0 },
            .w = b.width(),
            .h = b.height(),
        };
    }

    /// Brings a sketch panel's edge up to date with its sketch; what is on
    /// the panel keeps where it is in the space.
    pub fn syncSketchPanel(m: *Model, panel: usize) Error!void {
        const p = &m.panels.items[panel];
        // A shape's construction of its own, else its sketch's.
        const sk: *const sketch_.Sketch = if (p.construction) |*c| c else blk: {
            if (p.sketch == .none) return;
            const si = m.sketchIndex(p.sketch) orelse return;
            break :blk m.sketches.items[si].used();
        };
        const drawn = p.construction == null and m.sketchFigure(p.sketch) != null;
        // A sketch that no longer encloses leaves the edge as it was.
        const edge = (try m.sketchEdge(sk, p.islands, drawn)) orelse return;
        const origin: geom.Point = .{ .x = p.sketch_at.x + edge.min.x, .y = p.sketch_at.y + edge.min.y };
        const d: geom.Point = .{ .x = m.posOf(p).x - origin.x, .y = m.posOf(p).y - origin.y };
        for (p.regions.items) |rg| {
            const ro = m.posOf(rg);
            try m.setPlace(rg.id, .{ .x = ro.x + d.x, .y = ro.y + d.y });
        }
        for (p.art.items) |*pa| pa.at = .{ .x = pa.at.x + d.x, .y = pa.at.y + d.y };
        for (p.tiles.items) |*pt| pt.at = .{ .x = pt.at.x + d.x, .y = pt.at.y + d.y };
        try m.setPlace(p.id, origin);
        p.w = edge.w;
        p.h = edge.h;
        // A shape's sizes as typed, not as solved to the last bit (62, not
        // 62.000000000000014).
        if (p.construction != null) {
            p.w = cleanMm(p.w);
            p.h = cleanMm(p.h);
        { const po = m.posOf(p.*); try m.setPlace(p.id, .{ .x = cleanMm(po.x), .y = cleanMm(po.y) }); }
        }
        // A shape that is its box (a rectangle, level) keeps no edge: its
        // box is its outline, as a plain panel's was.
        // (Its ID is taken only when kept, so a document's op log replays
        // with the IDs it had.)
        if (p.construction != null and isBoxOutline(edge.art)) {
            p.edge = null;
        } else {
            var e = edge.art;
            e.id = m.newId();
            p.edge = e;
        }
        // The shapes drawn on it keep where they are in the space.
        try m.syncSketchPanelInk(panel);
    }

    /// Whether line art `pa` is one axis-aligned rectangle of straight
    /// sides.
    fn isBoxOutline(pa: PanelArt) bool {
        if (pa.shapes.len != 1) return false;
        const o = pa.shapes[0].outline;
        if (o.wires.len != 1 or o.wires[0].segments.len != 4) return false;
        for (o.wires[0].segments) |sg| switch (sg) {
            .line => |l| if (@abs(l[0].x - l[1].x) > 1e-9 and @abs(l[0].y - l[1].y) > 1e-9) return false,
            else => return false,
        };
        return true;
    }

    /// Makes again what a file does not hold (`forSaving`): each sketch
    /// panel's ink, from its sketch. The art read keeps its IDs and every
    /// setting (wrap, clearance, transform…); only its shapes are made, and
    /// no ID is taken, so an op log replays after it with the IDs it had.
    pub fn restoreDerived(m: *Model) Error!void {
        // Linked images: their bytes as this run read them (`linked.zig`).
        for (m.image_files.items) |*f| if (f.path.len > 0 and f.data.len == 0) {
            f.data = linked_.get(f.sha256) orelse &.{};
        };
        for (m.spaces.items) |sp| for (sp.images.items) |*im| if (im.path.len > 0 and im.data.len == 0) {
            im.data = linked_.get(im.sha256) orelse &.{};
        };
        // Figures drawn over sketches: their paths (and a pending draft's),
        // placements left as they were read.
        for (m.figures.items) |*f| {
            if (f.sketch == .none) continue;
            const ski = m.sketchIndex(f.sketch) orelse continue;
            const item = m.sketches.items[ski];
            f.paths = try m.figurePathsFrom(item.used(), f.*);
            if (item.accepted != null or f.pending != null) {
                var d = f.*;
                if (f.pending) |pm| {
                    d.inks = pm.inks;
                    d.fills = pm.fills;
                }
                f.draft = try m.figurePathsFrom(&item.sketch, d);
            }
        }
        // Figures' placements on panels: their ink at the width written.
        for (m.panels.items) |*pn| for (pn.art.items) |*art| {
            if (art.sketch_ink or art.figure == .none or art.shapes.len > 0 or !(art.ink_w > 0)) continue;
            const fi = m.figureIndex(art.figure) orelse continue;
            art.shapes = try m.figureShapes(fi, art.ink_w);
        };
        for (m.panels.items, 0..) |pn, pi| {
            if (pn.sketch == .none and pn.tiles.items.len == 0) continue;
            var read: std.ArrayList(PanelArt) = .empty;
            for (pn.art.items) |art| if (art.sketch_ink) try read.append(m.a(), art);
            if (read.items.len == 0) continue;
            try m.syncSketchPanelInk(pi);
            const p = &m.panels.items[pi];
            var k: usize = 0;
            for (p.art.items) |*art| {
                if (!art.sketch_ink) continue;
                if (k < read.items.len) {
                    var old = read.items[k];
                    if (old.figure == art.figure and old.cutout == art.cutout) {
                        old.shapes = art.shapes;
                        art.* = old;
                    } else art.id = old.id;
                } else art.id = m.newId();
                k += 1;
            }
        }
    }

    /// Makes a sketch panel's art from its sketch's drawings again: each
    /// drawing's ink as one piece of line art, set where the sketch is,
    /// that the panel's tracks flow round (at its clearance); each fill in
    /// a cutout style a cutout through the panel. The art made before is
    /// dropped; a clearance or wrap changed on it is kept.
    fn syncSketchPanelInk(m: *Model, panel: usize) Error!void {
        const p = &m.panels.items[panel];
        if (p.sketch == .none and p.tiles.items.len == 0) return;
        const al = m.a();
        var wrap: Wrap = .ink;
        var clearance: f64 = 1;
        var i = p.art.items.len;
        var at_index: usize = p.art.items.len;
        while (i > 0) {
            i -= 1;
            if (!p.art.items[i].sketch_ink) continue;
            const old = p.art.orderedRemove(i);
            if (!old.cutout and old.tile == .none) {
                wrap = old.wrap;
                clearance = old.clearance;
            }
            at_index = i;
        }
        var made: std.ArrayList(PanelArt) = .empty;
        if (p.sketch != .none) if (m.sketchIndex(p.sketch)) |si| {
            const at: geom.Point = .{ .x = p.sketch_at.x - m.posOf(p).x, .y = p.sketch_at.y - m.posOf(p).y };
            if (m.panelDrawing(panel)) |fi| try m.sketchArt(&made, m.sketches.items[si].used(), m.figures.items[fi], at, wrap, clearance, .none);
        };
        // Its panel tiles' drawings, each where its tile is: its
        // prototype's sketch's, then its own art.
        for (p.tiles.items) |pt| {
            const op = m.prototypeOf(pt.tile).on_panel orelse continue;
            if (m.sketchIndex(op.sketch)) |si| if (m.sketchFigure(op.sketch)) |fi|
                try m.sketchArt(&made, m.sketches.items[si].used(), m.figures.items[fi], pt.at, wrap, clearance, pt.tile);
            for (op.art) |pa| {
                var c = pa;
                c.id = m.newId();
                c.at = .{ .x = pt.at.x + pa.at.x, .y = pt.at.y + pa.at.y };
                c.sketch_ink = true;
                c.tile = pt.tile;
                try made.append(al, c);
            }
        }
        const q = &m.panels.items[panel];
        try q.art.insertSlice(al, @min(at_index, q.art.items.len), made.items);
    }

    /// A sketch drawing's art on a panel, its sketch's origin at `at`
    /// (panel frame), into `made`: its ink as one piece of line art that
    /// the panel's tracks flow round (at `clearance`), each fill in a
    /// cutout style a cutout through the panel. `tile`: the panel tile it
    /// is drawn for, if any.
    fn sketchArt(m: *Model, made: *std.ArrayList(PanelArt), sk: *const sketch_.Sketch, f: figure_.Figure, at: geom.Point, wrap: Wrap, clearance: f64, for_tile: TileId) Error!void {
        const al = m.a();
        const first = made.items.len;
        // Cutout fills cut the panel; fills in a style with a finish are
        // art of their own, one a style, named after it; the rest are its
        // drawing's ink.
        var kept: std.ArrayList(figure_.Fill) = .empty;
        var finished: std.ArrayList(figure_.Fill) = .empty;
        for (f.fills) |fill| {
            const fi = m.fillStyleIndex(fill.style) orelse continue;
            const st = m.fill_styles.items[fi];
            if (!st.cutout and st.finish.len > 0) {
                try finished.append(al, fill);
                continue;
            }
            if (!st.cutout) {
                try kept.append(al, fill);
                continue;
            }
            const region = try fillRegion(al, sk, fill, .solid);
            if (region.wires.len == 0) continue;
            const shapes = try al.alloc(art_.Shape, 1);
            shapes[0] = .{ .name = "cutout", .outline = region, .paint = .{} };
            try made.append(al, .{ .id = m.newId(), .name = try al.dupe(u8, m.nameOf(st)), .at = at, .shapes = shapes, .cutout = true, .wrap = .ink, .clearance = clearance, .figure = f.id, .sketch_ink = true, .tile = for_tile });
        }
        for (m.fill_styles.items) |st| {
            var mine: std.ArrayList(figure_.Fill) = .empty;
            for (finished.items) |fill| if (fill.style == st.id) try mine.append(al, fill);
            if (mine.items.len == 0) continue;
            var gf = f;
            gf.inks = &.{};
            gf.fills = mine.items;
            gf.paths = try m.figurePathsFrom(sk, gf);
            const fs = try figure_.ink(al, gf, figure_tolerance);
            if (fs.len == 0) continue;
            try made.append(al, .{ .id = m.newId(), .name = try al.dupe(u8, m.nameOf(st)), .at = at, .shapes = fs, .wrap = .ink, .clearance = clearance, .figure = f.id, .sketch_ink = true, .tile = for_tile });
        }
        var g = f;
        g.fills = kept.items;
        g.paths = try m.figurePathsFrom(sk, g);
        const shapes = try figure_.ink(al, g, figure_tolerance);
        if (shapes.len == 0) return;
        try made.insert(al, first, .{ .id = m.newId(), .name = try al.dupe(u8, m.nameOf(f)), .at = at, .shapes = shapes, .wrap = wrap, .clearance = clearance, .figure = f.id, .sketch_ink = true, .tile = for_tile });
    }

    /// `editSketch` as a draft: the sketch as it stands is kept as the
    /// accepted one (when no draft is pending yet), so the change shows
    /// in the sketch editor but reaches no use until `acceptSketch`.
    pub fn editSketchDraft(m: *Model, index: usize, edit: SketchEdit) Error!u32 {
        const it = try m.sketchAt(index);
        if (it.accepted == null) it.accepted = try it.sketch.clone(m.a());
        return m.editSketch(index, edit);
    }

    /// Accepts sketch `index`'s draft: its uses follow it now (its panels'
    /// edges, its drawings, what is solved from it).
    pub fn acceptSketch(m: *Model, index: usize) Error!void {
        const it = try m.sketchAt(index);
        if (it.accepted == null) return;
        it.accepted = null;
        it.version +%= 1;
        const sid = it.id;
        for (m.figures.items) |*f| if (f.sketch == sid) if (f.pending) |p| {
            f.inks = p.inks;
            f.fills = p.fills;
            f.pending = null;
        };
        try m.syncSketchFigures(sid);
        for (m.panels.items, 0..) |pn, pi| if (pn.sketch == sid) try m.syncSketchPanel(pi);
    }

    /// Drops sketch `index`'s draft: back to the sketch as last accepted.
    pub fn discardSketchDraft(m: *Model, index: usize) Error!void {
        const it = try m.sketchAt(index);
        const back = it.accepted orelse return;
        it.sketch = back;
        it.accepted = null;
        it.version +%= 1;
        for (m.figures.items) |*f| if (f.sketch == it.id) {
            f.pending = null;
        };
        try m.syncSketchFigures(it.id);
    }

    /// A grid shaped by object `obj` of sketch `sid` takes its counts.
    fn gridCounts(_: *Model, g: *Grid, sid: ObjectId, id: sketch_.GroupId, obj: *const sketch_.group.Group) void {
        if (g.sketch != sid or g.object == null or g.object.? != id) return;
        const n = struct {
            fn f(o: *const sketch_.group.Group, name: []const u8) ?u32 {
                const v = o.prop(name) orelse return null;
                return @intFromFloat(@max(1, @round(v)));
            }
        }.f;
        if (n(obj, "columns")) |c| g.shape.cols = c;
        if (n(obj, "rows") orelse n(obj, "rings")) |r| g.shape.rows = r;
    }

    /// What uses sketch `index`'s geometry by ID follows an object made
    /// again (`remap`): its drawings' inks and fills (their pending marks
    /// while a draft is open, so the accepted drawing stays as it was).
    /// Piece `p` with its geometry and points remapped; null when any is gone.
    fn remapPiece(remap: *const sketch_.composite.Remap, p: figure_.Piece) ?figure_.Piece {
        // A macro's indices first (its count changed), then IDs.
        var o = remap.piece(p);
        o.geom = remap.get(p.geom) orelse return null;
        if (o.from) |r| o.from.?.geom = remap.get(r.geom) orelse return null;
        if (o.to) |r| o.to.?.geom = remap.get(r.geom) orelse return null;
        return o;
    }

    /// The pieces drawings over sketch `index` hold (their inks and
    /// fills, the pending ones while a draft is open): bindings on its
    /// geometry, as its constraints are. From `a`.
    pub fn heldPieces(m: *const Model, al: Allocator, index: usize) Allocator.Error![]figure_.Piece {
        const it = m.sketches.items[index];
        var out: std.ArrayList(figure_.Piece) = .empty;
        for (m.figures.items) |f| if (f.sketch == it.id) {
            const marks: figure_.Marks = if (it.accepted != null) (f.pending orelse .{ .inks = f.inks, .fills = f.fills }) else .{ .inks = f.inks, .fills = f.fills };
            for (marks.inks) |k| try out.append(al, k.piece());
            for (marks.fills) |fl| try out.appendSlice(al, fl.pieces);
        };
        return out.items;
    }

    /// How few of count `name` object `obj` of sketch `index` may have:
    /// enough bind points for its constraints and its drawings' pieces.
    pub fn objectCountFloor(m: *const Model, al: Allocator, index: usize, obj: sketch_.GroupId, name: []const u8) Allocator.Error!u32 {
        const held = try m.heldPieces(al, index);
        return sketch_.composite.countFloor(&m.sketches.items[index].sketch, al, obj, name, held);
    }

    fn followRemap(m: *Model, index: usize, remap: *const sketch_.composite.Remap) Error!void {
        const it = m.sketches.items[index];
        const drafting = it.accepted != null;
        for (m.figures.items) |*f| if (f.sketch == it.id) {
            var marks: figure_.Marks = if (drafting) (f.pending orelse .{ .inks = f.inks, .fills = f.fills }) else .{ .inks = f.inks, .fills = f.fills };
            var inks: std.ArrayList(figure_.Ink) = .empty;
            for (marks.inks) |ink| if (remapPiece(remap, ink.piece())) |p| try inks.append(m.a(), .{ .geom = p.geom, .part = p.part, .from = p.from, .to = p.to, .style = ink.style });
            var fills: std.ArrayList(figure_.Fill) = .empty;
            fill: for (marks.fills) |fl| {
                const gs = try m.a().alloc(u32, fl.geoms.len);
                for (fl.geoms, gs) |g, *to| to.* = remap.get(g) orelse continue :fill;
                const ps = try m.a().alloc(figure_.Piece, fl.pieces.len);
                for (fl.pieces, ps) |p, *to| to.* = remapPiece(remap, p) orelse continue :fill;
                var copy = fl;
                copy.geoms = gs;
                copy.pieces = ps;
                try fills.append(m.a(), copy);
            }
            marks = .{ .inks = inks.items, .fills = fills.items };
            if (drafting) f.pending = marks else {
                f.inks = marks.inks;
                f.fills = marks.fills;
            }
        };
        // Its wires' paths follow too; one whose path is gone goes.
        for (it.sketch.wires.items) |*w| {
            if (w.removed) continue;
            var keep: std.ArrayList(sketch_.pieces.Piece) = .empty;
            for (w.pieces.items) |p| if (remapPiece(remap, p)) |q| try keep.append(m.a(), q);
            if (keep.items.len == 0) w.removed = true;
            w.pieces = keep;
        }
    }

    /// Changes a sketch (see `SketchEdit`) and solves it again. Returns the
    /// new geometry's or constraint's ID, where the edit makes one (else 0).
    pub fn editSketch(m: *Model, index: usize, edit: SketchEdit) Error!u32 {
        const sk = &(try m.sketchAt(index)).sketch;
        const sid = m.sketches.items[index].id;
        m.sketches.items[index].version +%= 1;
        defer for (m.panels.items, 0..) |pn, pi| if (pn.sketch == sid) {
            m.syncSketchPanel(pi) catch {};
        };
        defer m.syncSketchFigures(sid) catch {};
        // Expressions may name sheet cells: their values given now.
        defer if (edit == .param or edit == .expr) m.syncSketchCells() catch {};
        const al = m.a();
        const gpa = m.arena.child_allocator;
        switch (edit) {
            .object_prop => |e| {
                try sealedEdit(sk, edit);
                // The sketch's own allocator: what it makes lives in it.
                var remap: sketch_.composite.Remap = .{ .held = try m.heldPieces(m.a(), index) };
                sketch_.composite.setProp(sk, al, e.object, e.name, e.value, &remap) catch |err| return compositeError(err);
                try m.followRemap(index, &remap);
                // Its array grids take its counts.
                const obj = sk.groups.get(e.object) catch return error.BadSize;
                for (m.panels.items) |*pn| for (pn.grids.items) |*g| m.gridCounts(g, sid, e.object, obj);
                for (m.spaces.items) |sp| for (sp.grids.items) |*g| m.gridCounts(g, sid, e.object, obj);
                            _ = try sk.solve(gpa);
                m.revision += 1;
                return 0;
            },
            .drag, .drag_segment, .drag_geoms, .bezier_pull => {
                _ = try applySketchEdit(sk, al, gpa, edit);
                m.revision += 1;
                return 0;
            },
            else => {},
        }
        const out = try applySketchEdit(sk, al, gpa, edit);
        m.revision += 1;
        return out;
    }

    /// Edit `edit` made on sketch `sk` alone, with no model round it: a
    /// sketch's own geometry and constraints (the owner, 2026-11-29: a
    /// drawing tool's preview is its edit made on a copy, so the tool's
    /// geometry is made by one path). Not `object_prop`, which follows
    /// into the model. `al` the sketch's allocator, `gpa` scratch.
    pub fn applySketchEdit(sk: *sketch_.Sketch, al: Allocator, gpa: Allocator, edit: SketchEdit) Error!u32 {
        try sealedEdit(sk, edit);
        var out: u32 = 0;
        switch (edit) {
            .point => |e| out = try sk.addPoint(al, e.at, e.construction),
            .segment => |e| out = try sk.addSegment(al, e.a, e.b, e.construction),
            .circle => |e| out = if (e.object)
                sketch_.library.addCircle(sk, al, e.c, e.r, e.construction) catch |err| return libraryError(err)
            else
                try sk.addCircle(al, e.c, e.r, e.construction),
            .arc => |e| out = if (e.object)
                sketch_.library.addArcBy(sk, al, e.c, e.a, e.b, e.by, e.through, e.construction) catch |err| return libraryError(err)
            else
                try sk.addArcBy(al, e.c, e.a, e.b, e.by, e.through, e.construction),
            .line => |e| out = try sk.addLine(al, e.through, e.angle),
            .ray => |e| out = try sk.addRay(al, e.o, e.angle),
            .array => |e| {
                const r = @sqrt((e.to.x - e.at.x) * (e.to.x - e.at.x) + (e.to.y - e.at.y) * (e.to.y - e.at.y));
                const obj = (if (e.polar)
                    sketch_.composite.addPolar(sk, al, e.at, r, std.math.atan2(e.to.y - e.at.y, e.to.x - e.at.x), std.math.degreesToRadians(e.sweep), e.cols, e.rows)
                else
                    sketch_.composite.addRect(sk, al, .{ .x0 = @min(e.at.x, e.to.x), .y0 = @min(e.at.y, e.to.y), .x1 = @max(e.at.x, e.to.x), .y1 = @max(e.at.y, e.to.y) }, e.cols, e.rows)) catch |err| return compositeError(err);
                out = switch (sketch_.composite.arrayRefs(sk, obj) catch return error.BadSize) {
                    .polar => |p| p.centre,
                    .rect => |q| q.left,
                };
            },
            .tessellate => |e| {
                const areas = try sketch_.pieces.areasAround(sk, al, e.at);
                if (areas.len == 0) return error.NotEnclosed;
                out = try tessellateFound(sk, al, areas[@min(e.level, areas.len - 1)].found, e.at, e.sides, e.spacing, e.whole);
            },
            .tessellate_pieces => |e| out = try tessellateFound(sk, al, e.found, null, e.sides, 0, e.whole),
            .tessellate_area => |e| {
                if (e.g >= sk.geometry.items.len) return error.NoSuchItem;
                const t = switch (sk.geometry.items[e.g].kind) {
                    .tessellation => |t| t,
                    else => return error.NoSuchItem,
                };
                if (t.outline >= sk.tilings.items.len) return error.NoSuchItem;
                const areas = try sketch_.pieces.areasAround(sk, al, e.at);
                if (areas.len == 0) return error.NotEnclosed;
                var add: std.ArrayList(sketch_.pieces.Piece) = .empty;
                for (areas[@min(e.level, areas.len - 1)].found) |f| if (try sketch_.pieces.attach(sk, al, f, true)) |p| try add.append(al, p);
                const o = &sk.tilings.items[t.outline];
                var next: std.ArrayList(sketch_.pieces.Piece) = .empty;
                try next.appendSlice(al, o.pieces.items);
                try xorPieces(al, &next, add.items);
                // Nothing left: the tessellation has no area; refused.
                if (next.items.len == 0) return error.NotEnclosed;
                o.pieces = next;
                out = e.g;
            },
            .polar_grid => |e| {
                const obj = sketch_.composite.addPolarGrid(sk, al, e.c, e.r[0], e.r[1], e.t[0], e.t[1], e.cols, e.rings) catch |err| return compositeError(err);
                out = sketch_.composite.macroGeometry(sk, obj) orelse return error.BadSize;
            },
            .dial => |e| {
                const obj = sketch_.composite.addDial(sk, al, e.c, e.radii, e.t[0], e.t[1], e.large, e.small) catch |err| return compositeError(err);
                out = sketch_.composite.macroGeometry(sk, obj) orelse return error.BadSize;
            },
            .external => |e| {
                const obj = sketch_.composite.addExternal(sk, al, e.curves, e.construction) catch |err| return compositeError(err);
                sk.groups.setProp(al, obj, "reference", @floatFromInt(@intFromEnum(e.reference))) catch |err| return compositeError(err);
                sk.groups.setProp(al, obj, "face", @floatFromInt(e.face)) catch |err| return compositeError(err);
                out = (sk.groups.get(obj) catch return error.BadSize).geometry.items[0];
            },
            .polygon => |e| {
                const obj = sketch_.composite.addPolygon(sk, al, e.c, e.corner, e.sides, e.construction) catch |err| return compositeError(err);
                out = (sk.groups.get(obj) catch return error.BadSize).geometry.items[1];
            },
            .object_prop => return error.WrongKind,
            .round_rect => |e| {
                const obj = sketch_.library.addRoundRect(sk, al, e.variant, e.b, e.r, e.construction) catch |err| return libraryError(err);
                out = (sk.groups.get(obj) catch return error.BadSize).geometry.items[0];
            },
            .ellipse => |e| out = sketch_.library.addEllipse(sk, al, e.c, e.major, e.b, e.ends, e.construction) catch |err| return libraryError(err),
            .bezier => |e| out = try sk.addBezier(al, e.p[0], e.p[1], e.p[2], e.p[3], e.construction),
            .bezier_pull => |e| {
                _ = try sk.pullBezier(al, gpa, e.g, e.t, e.to);
                return 0;
            },
            .rect => |e| {
                const obj = sketch_.library.addRect(sk, al, e.variant, e.b, e.construction) catch |err| return libraryError(err);
                out = (sk.groups.get(obj) catch return error.BadSize).geometry.items[0];
            },
            .picture => |e| {
                const obj = sketch_.library.addPicture(sk, al, e.window, e.aspect, e.fit) catch |err| return libraryError(err);
                try sk.picture_links.append(al, .{ .group = obj, .name = try al.dupe(u8, e.name), .image = @intFromEnum(e.image) });
                out = (sk.groups.get(obj) catch return error.BadSize).geometry.items[0];
            },
            .picture_link => |e| {
                const l = sk.pictureLink(e.object) orelse blk: {
                    try sk.picture_links.append(al, .{ .group = e.object });
                    break :blk &sk.picture_links.items[sk.picture_links.items.len - 1];
                };
                l.name = try al.dupe(u8, e.name);
                l.image = @intFromEnum(e.image);
                const g = sk.groups.get(e.object) catch return error.NoSuchItem;
                if (e.image != .none and e.aspect > 0) _ = sketch_.library.refitPicture(sk, e.object, e.aspect, g.prop("aspect") orelse 1);
                _ = try sk.solve(gpa);
                // Cover and contain met the right way, the window now known.
                if (sketch_.library.pictureShape(sk, e.object)) |shp| {
                    const ww = std.math.hypot(shp.window[1].x - shp.window[0].x, shp.window[1].y - shp.window[0].y);
                    const wh = std.math.hypot(shp.window[3].x - shp.window[0].x, shp.window[3].y - shp.window[0].y);
                    if (wh > 0 and e.aspect > 0) _ = sketch_.library.refitPicture(sk, e.object, e.aspect, ww / wh);
                }
            },
            .picture_fit => |e| sketch_.library.setFit(sk, al, e.object, e.fit) catch |err| return libraryError(err),
            .path => |e| {
                const Ctx = struct {
                    sk: *const sketch_.Sketch,
                    exprs: []const []const u8,
                    fn text(ctx: ?*const anyopaque, id: topo_.builder.ExprId) ?[]const u8 {
                        const c: *const @This() = @ptrCast(@alignCast(ctx.?));
                        const i = @intFromEnum(id);
                        return if (i < c.exprs.len) c.exprs[i] else null;
                    }
                    fn lookup(ctx: ?*const anyopaque, id: topo_.builder.ExprId) ?f64 {
                        const c: *const @This() = @ptrCast(@alignCast(ctx.?));
                        return c.sk.evalExpr(text(ctx, id) orelse return null) catch null;
                    }
                };
                const ctx: Ctx = .{ .sk = sk, .exprs = e.exprs };
                const made = sketch_.from_path.addPath(sk, al, gpa, e.path, .{ .ctx = &ctx, .lookup = Ctx.lookup }, .{ .ctx = &ctx, .text = Ctx.text }) catch |err| return switch (err) {
                    error.OutOfMemory => error.OutOfMemory,
                    error.NoStart, error.Unresolved, error.Degenerate, error.WrongKind => error.BadValue,
                    else => error.NoSuchItem,
                };
                defer gpa.free(made);
                for (made) |g| if (g) |first| {
                    out = first;
                    break;
                };
                _ = try sk.solve(gpa);
            },
            .slot => |e| {
                const obj = sketch_.library.addSlot(sk, al, e.c0, e.c1, e.r, e.construction) catch |err| return libraryError(err);
                out = (sk.groups.get(obj) catch return error.BadSize).geometry.items[0];
            },
            .arc_slot => |e| {
                const obj = sketch_.library.addArcSlot(sk, al, e.ends, e.c, e.r, e.t0, e.t1, e.w, e.construction) catch |err| return libraryError(err);
                out = (sk.groups.get(obj) catch return error.BadSize).geometry.items[0];
            },
            .fillet => |e| {
                const f = sketch_.fillet;
                const c = f.corner(sk, .{ .g = e.a, .keep = e.keep_a }, .{ .g = e.b, .keep = e.keep_b }) catch |err| return filletError(err);
                const made = f.add(sk, al, c, e.kind, e.size, e.construction) catch |err| return filletError(err);
                out = (sk.groups.get(made.object) catch return error.BadSize).geometry.items[0];
            },
            .param_apply => |e| sketch_.library.apply(sk, al, gpa, e.object, e.param, e.value) catch |err| return libraryError(err),
            .explode => |id| sketch_.library.explode(sk, al, id) catch |err| return libraryError(err),
            .object_transform => |e| sketch_.library.setTransform(sk, al, gpa, e.object, e.xf) catch |err| return libraryError(err),
            .object_pivot => |e| sketch_.library.setPivot(sk, e.object, e.point) catch |err| return libraryError(err),
            .object_place => |e| sketch_.composite.place(sk, al, e.object, e.to) catch |err| return compositeError(err),
            .remove_object => |id| sketch_.composite.removeObject(sk, al, id) catch |err| return compositeError(err),
            .construction => |e| sketch_.composite.setTags(sk, al, e.gs, e.on) catch |err| return compositeError(err),
            .remove => |g| try sk.removeGeometry(g),
            .constrain => |c| {
                var k = c;
                k.name = try al.dupe(u8, c.name);
                out = try sk.addConstraint(al, k);
            },
            .unconstrain => |c| try sk.removeConstraint(c),
            .value => |e| try sk.setValue(e.c, e.value),
            .reference => |e| try sk.setDriving(e.c, !e.on),
            .place => |e| try sk.setPlace(e.c, e.place),
            .expr => |e| try sk.setExpr(al, e.c, e.text),
            .param => |e| try sk.setParam(al, e.name, e.expr),
            .unparam => |name| try sk.removeParam(name),
            .physical_when => |e| try sk.setPhysicalWhen(al, e.g, e.param),
            .crossing => |x| out = ((try sketch_.pieces.attachCrossing(sk, al, x, true)) orelse return error.NoSuchItem).geom,
            .wire => |e| {
                var ps: std.ArrayList(sketch_.pieces.Piece) = .empty;
                for (e.found) |f| if (try sketch_.pieces.attach(sk, al, f, true)) |p| try ps.append(al, p);
                if (ps.items.len == 0) return error.NoSuchItem;
                if (!try sketch_.wires.onePath(sk, al, ps.items)) return error.BadJoin;
                out = sketch_.wires.add(sk, al, ps.items, e.count) catch return error.BadSize;
            },
            .wire_count => |e| {
                if (e.w >= sk.wires.items.len or sk.wires.items[e.w].removed) return error.NoSuchItem;
                if (e.count > sketch_.wires.max_count or !std.math.isFinite(e.offset)) return error.BadSize;
                sk.wires.items[e.w].count = e.count;
                sk.wires.items[e.w].major = e.major;
                sk.wires.items[e.w].offset = e.offset;
                // A held part length follows the count: solved again.
                _ = try sk.solve(gpa);
                return e.w;
            },
            .unwire => |w| {
                if (w >= sk.wires.items.len) return error.NoSuchItem;
                sk.wires.items[w].removed = true;
                return 0;
            },
            .drag => |e| {
                _ = try sk.drag(al, gpa, e.p, e.to);
                return 0;
            },
            .drag_segment => |e| {
                _ = try sk.dragSegment(al, gpa, e.g, e.by);
                return 0;
            },
            .drag_geoms => |e| {
                _ = try sk.dragGeoms(al, gpa, e.gs, e.by);
                return 0;
            },
        }
        _ = try sk.solve(gpa);
        return out;
    }

    /// The layer checks: opacity or blending on a layer whose process
    /// ignores them, where it holds something; images printed under
    /// `min_print_dpi`. Allocated from `gpa`.
    pub fn layerIssues(m: *const Model, gpa: Allocator) Allocator.Error![]LayerIssue {
        var out: std.ArrayList(LayerIssue) = .empty;
        errdefer out.deinit(gpa);
        for (m.spaces.items, 0..) |sp, si| {
            for (0..sp.layers.items.len) |li| {
                const l = m.layerLook(si, li);
                if (!l.output.blends() and (l.opacity < 1 or l.blend != .normal) and m.layerUsed(si, li))
                    try out.append(gpa, .{ .space = si, .layer = li, .kind = .blend_ignored });
            }
            for (sp.images.items, 0..) |im, ii| {
                const li = sp.layerIndex(m.layerOf(si, im.id)) orelse continue;
                if (m.layerLook(si, li).output == .print and im.dpi() < min_print_dpi)
                    try out.append(gpa, .{ .space = si, .layer = li, .kind = .low_resolution, .image = ii });
            }
        }
        return out.toOwnedSlice(gpa);
    }

    /// Places a view of space `source` in space `host`, at `at` and
    /// `scale`; returns its index among the host's views. Refused when the
    /// source would show the host, directly or through its own views.
    pub fn addView(m: *Model, host: usize, source: usize, at: geom.Point, scale: f64) Error!usize {
        if (host >= m.spaces.items.len or source >= m.spaces.items.len) return error.NoSuchItem;
        if (!(scale > 0)) return error.BadSize;
        if (m.viewWouldCycle(host, source)) return error.ViewCycle;
        var buf: [96]u8 = undefined;
        const name = std.fmt.bufPrint(&buf, "View of {s}", .{m.nameOf(m.spaces.items[source])}) catch "View";
        const list = &m.spaces.items[host].views;
        const uid = CoreId.fresh();
        try m.setPlace(uid, at);
        try list.append(m.a(), .{ .id = uid, .source = m.spaces.items[source].id, .scale = scale });
        try m.nameItem(&list.items[list.items.len - 1], name);
        m.revision += 1;
        return list.items.len - 1;
    }

    /// Whether a view of `source` placed in `host` would show `host`
    /// inside itself: `source` is `host`, or reaches it through views.
    pub fn viewWouldCycle(m: *const Model, host: usize, source: usize) bool {
        if (host == source) return true;
        for (m.spaces.items[source].views.items) |v| {
            if (m.viewWouldCycle(host, m.spaceIndex(v.source) orelse continue)) return true;
        }
        return false;
    }

    pub fn moveView(m: *Model, host: usize, index: usize, at: geom.Point) Error!void {
        const list = m.spaces.items[host].views.items;
        if (index >= list.len) return error.NoSuchItem;
        if (list[index].id == .none) _ = try m.giveIds();
        try m.setPlace(list[index].id, at);
        m.revision += 1;
    }

    pub fn setViewScale(m: *Model, host: usize, index: usize, scale: f64) Error!void {
        const list = m.spaces.items[host].views.items;
        if (index >= list.len) return error.NoSuchItem;
        if (!(scale > 0)) return error.BadSize;
        list[index].scale = scale;
        m.revision += 1;
    }

    pub fn removeView(m: *Model, host: usize, index: usize) void {
        _ = m.spaces.items[host].views.orderedRemove(index);
        m.revision += 1;
    }

    /// Makes line art a cutout (a hole, on a panel) or plain art again.
    pub fn setArtCutout(m: *Model, panel: usize, index: usize, on: bool) Error!void {
        const list = m.panels.items[panel].art.items;
        if (index >= list.len) return error.NoSuchItem;
        list[index].cutout = on;
        // A hole keeps what flows away from it (by its ink, with the
        // clearance), unless told otherwise.
        if (on and list[index].wrap == .none) list[index].wrap = .ink;
        m.revision += 1;
    }

    /// Sets a rounded rectangle's corner radius, mm: it is redrawn.
    pub fn setArtCorner(m: *Model, panel: usize, index: usize, r: f64) Error!void {
        const list = m.panels.items[panel].art.items;
        if (index >= list.len) return error.NoSuchItem;
        if (!(r >= 0)) return error.BadSize;
        const pa = &list[index];
        const rr = switch (pa.prim) {
            .rounded => |rr| rr,
            else => return error.NoSuchItem,
        };
        const paint: art_.Paint = if (pa.shapes.len > 0) pa.shapes[0].paint else .{};
        pa.prim = .{ .rounded = .{ .w = rr.w, .h = rr.h, .r = r } };
        pa.shapes = try art_.primitive(m.a(), try m.a().dupe(u8, pa.name), pa.prim, paint);
        m.revision += 1;
    }

    /// Release panel: a panel made from a sketch goes back to being a view
    /// of its sketch, and its content layouts are set straight on its
    /// space, all where they were; the view takes the panel's place in its
    /// group. A panel holding line art not of a sketch is refused: line art
    /// is content, and a workspace holds none. Returns what takes the
    /// panel's place: the view, or nothing.
    pub fn releasePanel(m: *Model, panel: usize) Error!ObjectId {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        const p = m.panels.items[panel];
        if (p.art.items.len > 0 or p.grids.items.len > 0) return error.NoRoom;
        const space = m.spaceOf(panel);
        const d = m.posOf(p);
        var took: ObjectId = .none;
        if (p.sketch != .none) {
            took = m.newId();
            const on = m.panelLayer(panel);
            const views = &m.spaces.items[space].sketch_views;
            const vuid = took;
            try m.setPlace(vuid, p.sketch_at);
            try views.append(m.a(), .{ .id = took, .sketch = p.sketch });
            try m.admit(space, &views.items[views.items.len - 1].id, on);
        }
        const dst = m.spaces.items[space];
        for (p.regions.items) |r| {
            const ro = m.posOf(r);
            try m.setPlace(r.id, .{ .x = ro.x + d.x, .y = ro.y + d.y });
            try dst.regions.append(m.a(), r);
        }
        if (took != .none) m.replaceMember(p.id, took) else m.forget(p.id);
        _ = m.panels.orderedRemove(panel);
        m.revision += 1;
        return took;
    }

    /// Where `old` is a group's member, `new` takes its place.
    pub fn replaceMember(m: *Model, old: ObjectId, new: ObjectId) void {
        for (m.spaces.items) |sp| for (sp.groups.items) |*g| {
            for (g.members.items) |*mb| if (mb.* == old) {
                mb.* = new;
            };
        };
    }

    pub fn removeArt(m: *Model, panel: usize, index: usize) void {
        const gone = m.panels.items[panel].art.orderedRemove(index);
        m.forget(gone.id);
        m.revision += 1;
    }

    /// Sets a style's size as cap height, mm; every label using it changes.
    /// A style sized by its em is sized by cap height from then on.
    pub fn setCapHeight(m: *Model, style: StyleId, cap_height: f64) Error!void {
        if (!(cap_height > 0)) return error.BadSize;
        if (m.styleIndex(style) == null) return error.NoSuchStyle;
        m.textStyle(style).cap_height = cap_height;
        m.textStyle(style).em_size = null;
        m.revision += 1;
    }

    /// Sets a style's size as its em, mm (a point size: 12 pt is 25.4 × 12
    /// / 72 mm), as other software sizes type: its cap height then follows
    /// from its font. Until the font is resolved, `cap_per_em` of the em
    /// stands in for the cap height.
    pub fn setEmSize(m: *Model, style: StyleId, em: f64) Error!void {
        if (!(em > 0)) return error.BadSize;
        if (m.styleIndex(style) == null) return error.NoSuchStyle;
        m.textStyle(style).em_size = em;
        m.textStyle(style).cap_height = em * cap_per_em;
        m.revision += 1;
    }

    /// Sets a panel's margins, mm.
    /// Sets panel `panel`'s folds (plan 8): each inside it, its gap not
    /// negative.
    pub fn setPanelFolds(m: *Model, panel: usize, folds: []const Fold) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        const p = &m.panels.items[panel];
        for (folds) |f| {
            const len = if (f.upright) p.w else p.h;
            if (!(f.gap >= 0) or !(f.at > 0 and f.at < len)) return error.BadSize;
        }
        p.folds = try m.a().dupe(Fold, folds);
        m.revision += 1;
    }

    pub fn setPanelMargins(m: *Model, panel: usize, margins: Sides) Error!void {
        const p = &m.panels.items[panel];
        const ok = margins.left >= 0 and margins.right >= 0 and margins.top >= 0 and margins.bottom >= 0;
        if (!ok or margins.left + margins.right >= p.w or margins.top + margins.bottom >= p.h) return error.BadSize;
        p.margins = margins;
        p.default_margins = false;
        m.revision += 1;
    }

    /// Removes a panel with its regions; tiles placed only on it are
    /// removed too. Later panels move down one index.
    pub fn removePanel(m: *Model, panel: usize) void {
        const p = m.panels.orderedRemove(panel);
        m.forget(p.id);
        // The shapes drawn on it stay, straight on its space.
        for (m.panels.items) |*q| if (q.holder == p.id) {
            q.holder = .none;
        };
        for (p.regions.items) |r| m.forget(r.id);
        for (p.art.items) |pa| m.forget(pa.id);
        // Its tracks leave their flows; a flow left with none keeps its
        // text, unplaced, and lets go of its tiles.
        m.tidyFlows();
        for (p.grids.items) |g| for (g.instances.items) |inst| {
            m.tile(inst.tile).removed = true;
        };
        for (p.tiles.items) |pt| m.tile(pt.tile).removed = true;
        // Grids elsewhere following one of its own keep its shape.
        for (p.grids.items) |gone| for (m.panels.items) |*q| for (q.grids.items) |*g| if (g.link == gone.id) {
            g.shape = gone.shape;
            g.link = .none;
        };
        m.revision += 1;
    }

    fn placedElsewhere(m: *const Model, id: TileId) bool {
        return m.tileInFlows(id);
    }

    /// How much of a panel stays on the sheet however it is moved, mm on
    /// each axis: enough to grab it again (all of it, if it is smaller).
    pub const panel_grip = 5.0;

    /// The origin nearest `origin` that keeps a grip of panel `panel` on
    /// the sheet; past that, it may hang off any edge.
    pub fn clampOnSheet(m: *const Model, panel: usize, origin: geom.Point) geom.Point {
        if (!m.has_sheet) return origin;
        const p = m.panels.items[panel];
        const s = m.sheet;
        const gx = @min(panel_grip, p.w);
        const gy = @min(panel_grip, p.h);
        return .{
            .x = std.math.clamp(origin.x, gx - p.w, s.w - gx),
            .y = std.math.clamp(origin.y, gy - p.h, s.h - gy),
        };
    }

    /// Whether box `b` keeps a grip on the sheet (see `panel_grip`).
    pub fn gripsSheet(m: *const Model, b: geom.Box) bool {
        // With no sheet, there is nothing to keep a grip on.
        if (!m.has_sheet) return true;
        const s = m.sheet.box();
        const tol = 1e-9;
        const ox = @min(b.x1, s.x1) - @max(b.x0, s.x0);
        const oy = @min(b.y1, s.y1) - @max(b.y0, s.y0);
        return ox >= @min(panel_grip, b.width()) - tol and oy >= @min(panel_grip, b.height()) - tol;
    }

    /// Whether a box lies on the sheet. Panels are placed and moved only
    /// within it (they may overlap each other); a sheet change that leaves
    /// one hanging over the edge is reported by the checks instead.
    pub fn onSheet(m: *const Model, b: geom.Box) bool {
        if (!m.has_sheet) return true;
        return within(b, m.sheet.box());
    }

    /// The first "<prefix>N" not yet used by a panel or other object of
    /// space `space` (Panel1).
    pub fn nextPanelName(m: *const Model, buf: []u8, space: ObjectId, prefix: []const u8) []const u8 {
        return m.freshName(buf, .{ .space = space }, prefix);
    }

    pub fn addRegion(m: *Model, parent: Parent, name: []const u8, region: TileRegion, origin: geom.Point) Error!usize {
        if (!(region.pitch > 0 and region.w > 0 and region.h > 0)) return error.BadSize;
        var r = region;
        r.id = m.newId();
        try m.setPlace(r.id, origin);
        try m.setName(r.id, name);
        r.path = .empty;
        // A track is one line: one thickness across.
        if (r.kind == .track) {
            if (r.major() == .row) r.h = 1 else r.w = 1;
        }
        // A flow of its own, running through it once it is there.
        const fi = try m.newFlow(name, .none);
        r.flow = m.flows.items[fi].id;
        const regions = m.regionList(parent);
        try regions.append(m.a(), r);
        try m.flowInsertTracks(fi, 0, &.{r.id});
        m.revision += 1;
        return regions.items.len - 1;
    }

    /// Adds a closed track (plan 7) whose soft area is `w` × `h` mm with
    /// its top-left corner at `origin`, its pieces sized to `prototype`
    /// (new pieces in its flow are that), going round `ring`'s path.
    /// Returns its index.
    pub fn addClosedTrack(m: *Model, parent: Parent, name: []const u8, origin: geom.Point, w: f64, h: f64, prototype: ?PrototypeId, ring: Ring) Error!usize {
        if (!(ring.depth > 0) or ring.depth * 2 >= @min(w, h) and ring.shape != .path) return error.BadSize;
        const ri = try m.addRegion(parent, name, .{ .w = w, .h = h, .pitch = 1, .kind = .track, .prototype = prototype }, origin);
        const r = &m.regionsIn(parent)[ri];
        // addRegion makes a track one line thick; a ring keeps its area.
        r.w = w;
        r.h = h;
        try m.setRing(parent, ri, ring);
        return ri;
    }

    /// Makes track `region` closed with `ring` (its points copied), or
    /// open again (null).
    pub fn setRing(m: *Model, parent: Parent, region: usize, ring: ?Ring) Error!void {
        if (!m.hasParent(parent)) return error.NoSuchItem;
        const regs = m.regionsIn(parent);
        if (region >= regs.len) return error.NoSuchItem;
        if (ring) |g| {
            if (!(g.depth > 0)) return error.BadSize;
            if (g.shape == .path and g.points.len < 3) return error.BadSize;
            var c = g;
            c.points = try m.a().dupe(geom.Point, g.points);
            regs[region].ring = c;
        } else regs[region].ring = null;
        m.revision += 1;
    }

    pub const Tracks = struct {
        name: []const u8,
        /// The region's top-left corner in the panel frame, mm.
        origin: geom.Point,
        /// Rows (a column of rows, or a row track) or columns.
        major: Major = .row,
        /// A region that makes its tracks as needed, or one track.
        kind: TileRegion.Kind = .region,
        /// What sizes the segments: a tile prototype (as thick as its
        /// smallest tile, as long as one at least), or a text style (one
        /// line thick at `pitch`, its line pitch). One of the two.
        prototype: ?PrototypeId = null,
        style: ?StyleId = null,
        /// How many segments the soft area holds, and each one's length, u.
        count: usize,
        length: f64,
        pitch: f64,
    };

    /// Adds a track sized to a prototype or a text style (see `Tracks`):
    /// its first segment, and a soft area `count` segments thick for the
    /// rest to expand into. The user adds the content. Returns the region's
    /// index.
    pub fn addTracks(m: *Model, parent: Parent, t: Tracks) Error!usize {
        var along: f64 = 0;
        var across: f64 = 1;
        if (t.prototype) |pid| {
            if (m.protoIndex(pid) == null) return error.NoSuchPrototype;
            const pr = m.proto(pid).*;
            along = pr.smallest(t.major, .along);
            across = pr.smallest(t.major, .across);
        } else if (t.style) |sid| {
            if (m.styleIndex(sid) == null) return error.NoSuchStyle;
        } else return error.NoSuchPrototype;
        if (t.count == 0 or !(t.length > 0) or !(t.length >= along - 1e-9)) return error.BadSize;
        const thickness = @as(f64, @floatFromInt(t.count)) * across;
        const r = try m.addRegion(parent, t.name, .{
            
            .w = if (t.major == .row) t.length else thickness,
            .h = if (t.major == .row) thickness else t.length,
            .pitch = t.pitch,
            .direction = TileRegion.oriented(t.major).direction,
            .rotation = TileRegion.oriented(t.major).rotation,
            .stack = TileRegion.oriented(t.major).stack,
            .kind = t.kind,
            .prototype = t.prototype,
            .style = t.style,
        }, t.origin);
        // Segments come as the flow needs them, along its path, within the
        // soft area `count` segments thick.
        return r;
    }

    /// Removes track or region `region` of `panel`. Its flow goes on in
    /// its other tracks; left with none, it keeps its text, unplaced, and
    /// lets go of its tiles (as a removed panel's tracks do).
    pub fn removeRegion(m: *Model, parent: Parent, region: usize) Error!void {
        if (!m.hasParent(parent) or region >= m.regionsIn(parent).len) return error.NoSuchRow;
        const r = m.regionList(parent).orderedRemove(region);
        m.forget(r.id);
        m.tidyFlows();
        m.revision += 1;
    }

    /// Sets the way track or region `region`'s baselines run and how its
    /// content stands on them, degrees (see `TileRegion.direction`). Turned
    /// between rows and columns, its length stays its length: a track
    /// stays one thick, a region keeps its depth, and a region stacks on
    /// the side its new axis case does. A flow's tracks all run one way, so
    /// that turn is refused for a track sharing its flow (`BadJoin`).
    pub fn setOrientation(m: *Model, parent: Parent, region: usize, direction: f64, rotation: f64) Error!void {
        if (!m.hasParent(parent) or region >= m.regionsIn(parent).len) return error.NoSuchRow;
        if (!std.math.isFinite(direction) or !std.math.isFinite(rotation)) return error.BadSize;
        const r = &m.regionsIn(parent)[region];
        const before = r.major();
        var next = r.*;
        next.direction = direction;
        next.rotation = rotation;
        const after = next.major();
        if (after != before) {
            if (m.trackFlow(parent, region)) |f| if (f.trackCount() > 1) return error.BadJoin;
            std.mem.swap(f64, &r.w, &r.h);
            if (r.kind == .region) r.stack = TileRegion.oriented(after).stack;
        }
        r.direction = direction;
        r.rotation = rotation;
        m.revision += 1;
    }

    /// Makes region `region` of `panel` into tracks, one a row (or
    /// column), each one thick at its origin in `origins` (panel mm, top
    /// left, as `TileRegion.origin`): the region becomes the first, and the
    /// rest follow it in its flow, so its content runs
    /// on through them as it did (named after it, numbered within the panel:
    /// keys1, keys2 …). Its path's control points go (a track's
    /// path is its own); its length stays. Returns how many tracks.
    pub fn splitIntoTracks(m: *Model, parent: Parent, region: usize, origins: []const geom.Point) Error!usize {
        if (!m.hasParent(parent) or region >= m.regionsIn(parent).len) return error.NoSuchRow;
        if (origins.len == 0) return error.BadSize;
        const r0 = m.regionsIn(parent)[region];
        if (r0.kind != .region) return error.BadJoin;
        const base = try m.a().dupe(u8, m.nameOf(r0));
        const into = r0.flow;
        var pos = m.flowPosition(parent, region) orelse return error.BadJoin;
        var name_buf: [160]u8 = undefined;
        var ib: [96]u8 = undefined;
        // Its own name gives way, and numbers follow its stem (Rows1 →
        // Rows1, Rows2 …; keys → keys1, keys2 …).
        const stem = std.mem.trimEnd(u8, names.identifier(&ib, base, "Track"), "0123456789");
        try m.setName(m.regionsIn(parent)[region].id, "");
        for (origins, 0..) |o, k| {
            const name = m.freshName(&name_buf, m.containerOf(parent), stem);
            if (k == 0) {
                const r = &m.regionsIn(parent)[region];
                r.kind = .track;
                try m.setName(r.id, name);
                try m.setPlace(r.id, o);
                if (r.major() == .row) r.h = 1 else r.w = 1;
                r.path = .empty;
                continue;
            }
            const t = m.regionsIn(parent)[region];
            const ri = try m.addRegion(parent, name, t, o);
            // Its own flow, made for it, gives way to the region's.
            const own = m.regionsIn(parent)[ri].flow;
            pos += 1;
            try m.assignTrack(parent, ri, into, pos);
            if (m.flowIndex(own)) |fi| if (m.flows.items[fi].trackCount() == 0 and m.flows.items[fi].items.items.len == 0) {
                _ = m.flows.orderedRemove(fi);
            };
        }
        m.revision += 1;
        return origins.len;
    }

    /// The lowest-numbered designator `prefix`1, `prefix`2 … not taken.
    fn nextDesignator(m: *const Model, buf: []u8, prefix: []const u8) []const u8 {
        return m.freshName(buf, .keys, prefix);
    }

    // Flows ------------------------------------------------------------

    /// The index of flow `id`, if it is one.
    pub fn flowIndex(m: *const Model, id: ObjectId) ?usize {
        if (id == .none) return null;
        for (m.flows.items, 0..) |f, i| if (f.id == id) return i;
        return null;
    }

    /// Puts tracks `ids` into flow `fi` before its track `at` (its track
    /// count: at the end), in its core order and its ObjectId list alike.
    fn flowInsertTracks(m: *Model, fi: usize, at: usize, ids: []const ObjectId) Error!void {
        _ = try m.giveIds();
        const f = m.flows.items[fi];
        const uids = try m.a().alloc(CoreId, ids.len);
        for (ids, uids) |id, *u| {
            const t = m.trackById(id) orelse return error.NoSuchObject;
            u.* = m.trackPtr(t).id;
        }
        f.order.s.insert(m.a(), @intCast(at), uids) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.BadJoin,
        };
    }

    /// Puts track `id` (core ID `uid`) into flow `fi` before its track
    /// `at`: for a track not yet in its parent's list.
    fn flowPutTrack(m: *Model, fi: usize, at: usize, id: ObjectId, uid: CoreId) Error!void {
        const f = m.flows.items[fi];
        f.order.s.insert(m.a(), @intCast(at), &.{uid}) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.BadJoin,
        };
        _ = id;
    }

    /// Takes flow `fi`'s track `k` out of it.
    fn flowRemoveTrack(m: *Model, fi: usize, k: usize) void {
        const f = m.flows.items[fi];
        f.order.s.remove(m.a(), @intCast(k), 1) catch {};
    }

    /// On opening: tracks gone dropped from every flow's order.
    pub fn flowTracksFromOrder(m: *Model) Error!void {
        var ids: std.AutoHashMapUnmanaged(CoreId, void) = .empty;
        defer ids.deinit(m.arena.child_allocator);
        for (0..m.parentCount()) |i| for (m.regionsIn(m.parentAt(i))) |r| {
            if (r.id != .none) try ids.put(m.arena.child_allocator, r.id, {});
        };
        for (m.flows.items) |f| {
            var k: u32 = 0;
            while (k < f.order.s.len()) {
                if (ids.contains(f.order.s.at(k))) k += 1 else f.order.s.remove(m.a(), k, 1) catch {};
            }
        }
    }

    /// The index of the flow track `region` of `panel` is assigned to.
    pub fn trackFlowIndex(m: *const Model, parent: Parent, region: usize) ?usize {
        return m.flowIndex(m.regionsIn(parent)[region].flow);
    }

    /// The flow track `region` of `panel` is assigned to.
    pub fn trackFlow(m: *const Model, parent: Parent, region: usize) ?*const Flow {
        return m.flows.items[m.trackFlowIndex(parent, region) orelse return null];
    }

    /// Whether track `region` of `panel` is the first of its flow's: the
    /// one its content starts in (as a thread's first track held it).
    pub fn firstOfFlow(m: *const Model, parent: Parent, region: usize) bool {
        const f = m.trackFlow(parent, region) orelse return true;
        return f.trackCount() == 0 or f.trackAt(0) == m.regionsIn(parent)[region].id;
    }

    /// The content of track `region`'s flow, where that track starts it:
    /// on the flow's first track, all of it; on the others, nothing. (So
    /// a pass over every track meets each flow's content once.)
    pub fn ownItems(m: *const Model, parent: Parent, region: usize) []const Item {
        if (!m.firstOfFlow(parent, region)) return &.{};
        const f = m.trackFlow(parent, region) orelse return &.{};
        return f.items.items;
    }

    /// The content of the flow track `region` of `panel` is assigned to,
    /// whichever of its tracks it is.
    pub fn flowItems(m: *const Model, parent: Parent, region: usize) []const Item {
        const f = m.trackFlow(parent, region) orelse return &.{};
        return f.items.items;
    }

    /// The first paragraph's style of track `region`'s flow, where the
    /// track starts it (else null, as `ownItems`).
    pub fn ownParagraph(m: *const Model, parent: Parent, region: usize) ?ParaId {
        if (!m.firstOfFlow(parent, region)) return null;
        const f = m.trackFlow(parent, region) orelse return null;
        return f.paragraph;
    }

    /// The new-paragraph indent of track `region`'s flow, u.
    pub fn trackIndent(m: *const Model, parent: Parent, region: usize) f64 {
        const f = m.trackFlow(parent, region) orelse return 0;
        return f.indent;
    }

    /// The flow track `region` of `panel` is assigned to, to change. Every
    /// track has one (`addRegion`, `copyRegion`).
    fn flowOf(m: *Model, parent: Parent, region: usize) *Flow {
        return m.flows.items[m.trackFlowIndex(parent, region).?];
    }

    fn flow(m: *Model, parent: Parent, region: usize) *std.ArrayList(Item) {
        return &m.flowOf(parent, region).items;
    }

    /// A new flow named `name` (or, when a flow has that name, `name` 2,
    /// 3 …) running through track `track` (or none), empty. Returns its
    /// index.
    fn newFlow(m: *Model, name: []const u8, track: ObjectId) Error!usize {
        var nb: [160]u8 = undefined;
        var ib: [96]u8 = undefined;
        const id = names.identifier(&ib, name, "Flow");
        const unique = if (!m.nameTaken(.flows, id)) id else m.freshName(&nb, .flows, "Flow");
        const f: Flow = .{ .id = m.newId(), .name = try m.a().dupe(u8, unique) };
        _ = try m.adopt("flows", f);
        const fi = m.flows.items.len - 1;
        if (track != .none) try m.flowInsertTracks(fi, 0, &.{track});
        return fi;
    }

    /// Whether a flow is named `name`.
    pub fn flowNamed(m: *const Model, name: []const u8) bool {
        for (m.flows.items) |f| if (std.mem.eql(u8, f.name, name)) return true;
        return false;
    }

    /// Flows after tracks have gone: each loses the tracks no longer
    /// there; one left with none keeps its text, unplaced, and lets go of
    /// its tiles (removed, unless placed in another flow); one left with
    /// nothing at all goes.
    fn tidyFlows(m: *Model) void {
        for (m.flows.items, 0..) |f, fi| {
            var k: usize = 0;
            while (k < f.trackCount()) {
                if (m.trackById(f.trackAt(k)) == null) m.flowRemoveTrack(fi, k) else k += 1;
            }
        }
        var i: usize = 0;
        while (i < m.flows.items.len) {
            const f = m.flows.items[i];
            if (f.trackCount() > 0 or f.first_order) {
                i += 1;
                continue;
            }
            var j: usize = 0;
            var text = false;
            while (j < f.items.items.len) {
                if (f.items.items[j].tileOf()) |tid| {
                    _ = f.items.orderedRemove(j);
                    if (!m.tileInFlows(tid)) if (m.tileIndex(tid) != null) {
                        m.tile(tid).removed = true;
                    };
                } else {
                    if (f.items.items[j].what == .run) text = true;
                    j += 1;
                }
            }
            if (!text) _ = m.flows.orderedRemove(i) else i += 1;
        }
    }

    /// Whether tile `id` is in any flow's content.
    fn tileInFlows(m: *const Model, id: TileId) bool {
        for (m.flows.items) |f| for (f.items.items) |item| if (item.tileOf() == id) return true;
        return false;
    }

    /// A new flow named `name`, empty and unplaced. Returns its ID.
    // Pages, page layouts and articles (plan 10) ---------------------

    /// Adds a page layout `w` × `h` mm named `name`; its index.
    pub fn addPageLayout(m: *Model, name: []const u8, w: f64, h: f64) Error!usize {
        if (!(w > 0 and h > 0)) return error.BadSize;
        if (m.canvasIndex() == null) return error.NoRoom;
        const sid = m.spaces.items.len;
        _ = try m.adopt("spaces", .{ .id = m.newId(), .bound = .{ .x0 = 0, .y0 = 0, .x1 = w, .y1 = h }, .page_layout = .{ .w = w, .h = h } });
        try m.nameItem(m.spaces.items[m.spaces.items.len - 1], name);
        try m.addBaseLayer(sid);
        m.revision += 1;
        return sid;
    }

    /// Makes track `region` of `parent` a page layout's body track (the
    /// article's text runs through it) or furniture.
    pub fn setRegionBody(m: *Model, parent: Parent, region: usize, body: bool) Error!void {
        if (!m.hasParent(parent) or region >= m.regionsIn(parent).len) return error.NoSuchRow;
        m.regionsIn(parent)[region].body = body;
        m.revision += 1;
    }

    /// Adds an article: flow `flow` set on pages from page layout
    /// `layout` (a space's ID). Its index.
    pub fn addArticle(m: *Model, name: []const u8, layout: ObjectId, flow_id: ObjectId) Error!usize {
        const li = m.spaceIndex(layout) orelse return error.NoSuchItem;
        if (m.spaces.items[li].page_layout == null) return error.NoSuchItem;
        const fi = m.flowIndex(flow_id) orelse return error.NoSuchObject;
        m.flows.items[fi].first_order = true;
        try m.articles.append(m.a(), .{ .id = m.newId(), .name = try m.a().dupe(u8, name), .layout = layout, .flow = flow_id });
        m.revision += 1;
        try m.syncArticles();
        return m.articles.items.len - 1;
    }

    pub fn articleIndex(m: *const Model, id: ObjectId) ?usize {
        if (id == .none) return null;
        for (m.articles.items, 0..) |x, i| if (x.id == id) return i;
        return null;
    }

    /// Sets article `id`'s settings (its layouts, facing), its pages and
    /// made state kept.
    pub fn setArticle(m: *Model, id: ObjectId, next: Article) Error!void {
        const k = m.articleIndex(id) orelse return error.NoSuchObject;
        var n = next;
        n.id = id;
        n.name = try m.a().dupe(u8, next.name);
        n.made_from = m.articles.items[k].made_from;
        m.articles.items[k] = n;
        m.revision += 1;
    }

    /// How many pages article `id` takes (the app's count, as its text
    /// lays out), at least one.
    pub fn setArticlePages(m: *Model, id: ObjectId, pages: u32) Error!void {
        const k = m.articleIndex(id) orelse return error.NoSuchObject;
        m.articles.items[k].pages = @max(1, @min(pages, 999));
        m.revision += 1;
    }

    /// Article `id`'s pages' spaces, by number (index 0: page 1); null
    /// where a page is not made.
    pub fn articlePages(m: *const Model, al: Allocator, id: ObjectId) Allocator.Error![]?usize {
        const k = m.articleIndex(id) orelse return &.{};
        const out = try al.alloc(?usize, m.articles.items[k].pages);
        @memset(out, null);
        for (m.spaces.items, 0..) |sp, si| if (sp.page) |pg| {
            if (pg.article == id and pg.number >= 1 and pg.number <= out.len) out[pg.number - 1] = si;
        };
        return out;
    }

    /// The layout article `a` sets page `number` on.
    fn layoutFor(m: *const Model, ar: Article, number: u32) ?usize {
        if (ar.facing and number % 2 == 0) if (m.spaceIndex(ar.layout_left)) |l| return l;
        return m.spaceIndex(ar.layout);
    }

    /// What an article's pages are made from: its layouts' trims, tracks
    /// and furniture text, its flow, its name and facing.
    fn layoutSignature(m: *const Model, ar: Article) u64 {
        var h: std.hash.Wyhash = .init(0);
        h.update(ar.name);
        h.update(std.mem.asBytes(&ar.facing));
        h.update(std.mem.asBytes(&ar.flow));
        for ([_]ObjectId{ ar.layout, ar.layout_left }) |lid| {
            const li = m.spaceIndex(lid) orelse continue;
            const sp = m.spaces.items[li].*;
            if (sp.bound) |b| h.update(std.mem.asBytes(&b));
            for (sp.regions.items) |r| {
                h.update(m.nameOf(r));
                h.update(std.mem.asBytes(&m.posOf(r)));
                h.update(std.mem.asBytes(&r.w));
                h.update(std.mem.asBytes(&r.h));
                h.update(std.mem.asBytes(&r.pitch));
                h.update(std.mem.asBytes(&r.body));
                h.update(std.mem.asBytes(&r.alignment));
                if (r.style) |st| h.update(std.mem.asBytes(&st));
                if (r.body) continue;
                const fi = m.flowIndex(r.flow) orelse continue;
                const f = m.flows.items[fi];
                h.update(std.mem.asBytes(&f.style));
                for (f.items.items) |it| switch (it.what) {
                    .run => |run| {
                        h.update(run.content);
                        h.update(std.mem.asBytes(&run.style));
                    },
                    .hard_break => h.update("\n"),
                    .paragraph => |pp| h.update(std.mem.asBytes(&pp)),
                    .table => |t| t.hash(&h),
                    .tile => {},
                };
            }
        }
        return h.final();
    }

    /// `text` with the page fields filled: {page}, {pages}, {article}.
    pub fn fillPageFields(al: Allocator, text: []const u8, page: u32, pages: u32, article: []const u8) Allocator.Error![]const u8 {
        // Typed as text into LaTeX-style markup, the braces are escaped.
        const Field = struct { plain: []const u8, escaped: []const u8, which: u2 };
        const fields = [_]Field{
            .{ .plain = "{pages}", .escaped = "\\{pages\\}", .which = 1 },
            .{ .plain = "{page}", .escaped = "\\{page\\}", .which = 0 },
            .{ .plain = "{article}", .escaped = "\\{article\\}", .which = 2 },
        };
        var out: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        outer: while (i < text.len) {
            const rest = text[i..];
            for (fields) |f| for ([_][]const u8{ f.plain, f.escaped }) |form| {
                if (!std.mem.startsWith(u8, rest, form)) continue;
                switch (f.which) {
                    0 => try out.print(al, "{d}", .{page}),
                    1 => try out.print(al, "{d}", .{pages}),
                    else => try out.appendSlice(al, article),
                }
                i += form.len;
                continue :outer;
            };
            try out.append(al, text[i]);
            i += 1;
        }
        return out.toOwnedSlice(al);
    }

    /// Makes each article's pages as its count and layouts say: missing
    /// pages made from their layout (body tracks joined to the article's
    /// flow in page order, furniture copied with its fields filled),
    /// pages past the count removed, every page made again when what
    /// they are made from changed; and its overview's insets. Run after
    /// every action.
    pub fn syncArticles(m: *Model) Error!void {
        for (0..m.articles.items.len) |ai| {
            const ar = m.articles.items[ai];
            if (m.spaceIndex(ar.layout) == null or m.flowIndex(ar.flow) == null) continue;
            const sig = m.layoutSignature(ar);
            var changed = false;
            // Pages past the count, or all when what they are made from
            // changed (pages' furniture shows the page count too).
            var k = m.spaces.items.len;
            while (k > 0) {
                k -= 1;
                const pg = m.spaces.items[k].page orelse continue;
                if (pg.article != ar.id) continue;
                if (sig != ar.made_from or pg.number > ar.pages) {
                    // Its furniture's own flows go with it.
                    var own: [64]ObjectId = undefined;
                    var n: usize = 0;
                    for (m.spaces.items[k].regions.items) |r| if (r.flow != ar.flow and n < own.len) {
                        own[n] = r.flow;
                        n += 1;
                    };
                    try m.removeSpace(k);
                    for (own[0..n]) |fid| if (m.flowIndex(fid)) |fi| {
                        if (m.flows.items[fi].trackCount() == 0) _ = m.flows.orderedRemove(fi);
                    };
                    changed = true;
                }
            }
            if (m.overviewOf(ar.id) == null) try m.makeOverview(ar);
            const al = m.arena.child_allocator;
            const have = try m.articlePages(al, ar.id);
            defer al.free(have);
            for (have, 1..) |got, number| {
                if (got) |pi| {
                    // Its folios, the count having changed.
                    const li = m.layoutFor(ar, @intCast(number)) orelse continue;
                    const lregs = m.spaces.items[li].regions.items;
                    const pregs = m.spaces.items[pi].regions.items;
                    for (lregs, 0..) |lr, j| if (!lr.body and j < pregs.len) try m.fillFurniture(ar, @intCast(number), lr.flow, pregs[j].flow);
                    continue;
                }
                try m.makePage(ar, @intCast(number));
                changed = true;
            }
            m.articles.items[ai].made_from = sig;
            if (changed) try m.makeOverview(m.articles.items[ai]);
        }
    }

    /// The space of article `id`'s overview.
    pub fn overviewOf(m: *const Model, id: ObjectId) ?usize {
        for (m.spaces.items, 0..) |sp, i| if (sp.pages_of == id) return i;
        return null;
    }

    /// Furniture flow `dst_id` on page `number` of article `ar` set from
    /// its layout track's flow `src_id`: its text, the page fields
    /// filled. Left as it is when that is what it holds already.
    fn fillFurniture(m: *Model, ar: Article, number: u32, src_id: ObjectId, dst_id: ObjectId) Error!void {
        const src = m.flowIndex(src_id) orelse return;
        const dst = m.flowIndex(dst_id) orelse return;
        const al = m.arena.child_allocator;
        var want: std.ArrayList(Item) = .empty;
        defer {
            for (want.items) |it| if (it.what == .run) al.free(it.what.run.content);
            want.deinit(al);
        }
        for (m.flows.items[src].items.items) |it| {
            var n = it;
            switch (it.what) {
                .run => |run| n.what = .{ .run = .{ .style = run.style, .content = try fillPageFields(al, run.content, number, ar.pages, ar.name), .equation = run.equation } },
                .tile => continue,
                else => {},
            }
            try want.append(al, n);
        }
        const have = m.flows.items[dst].items.items;
        const same = have.len == want.items.len and for (have, want.items) |h, w| {
            if (std.meta.activeTag(h.what) != std.meta.activeTag(w.what)) break false;
            if (h.what == .run and !std.mem.eql(u8, h.what.run.content, w.what.run.content)) break false;
        } else true;
        if (same) return;
        const sf = m.flows.items[src];
        const d = m.flows.items[dst];
        d.style = sf.style;
        d.paragraph = sf.paragraph;
        d.paragraph_default = sf.paragraph_default;
        d.leading = sf.leading;
        d.markup = sf.markup;
        d.items.clearRetainingCapacity();
        for (want.items) |w| {
            var n = w;
            if (w.what == .run) n.what.run.content = try m.a().dupe(u8, w.what.run.content);
            try d.items.append(m.a(), n);
        }
        m.revision += 1;
    }

    /// Page `number` of article `ar` made from its layout.
    fn makePage(m: *Model, ar: Article, number: u32) Error!void {
        const li = m.layoutFor(ar, number) orelse return;
        const lay = m.spaces.items[li].*;
        const pl = lay.page_layout orelse PageLayout{};
        const sid = m.spaces.items.len;
        var nb: [160]u8 = undefined;
        const name = std.fmt.bufPrint(&nb, "{s}, page {d}", .{ ar.name, number }) catch "Page";
        _ = try m.adopt("spaces", .{ .id = m.newId(), .bound = lay.bound orelse .{ .x0 = 0, .y0 = 0, .x1 = pl.w, .y1 = pl.h }, .page = .{ .article = ar.id, .number = number } });
        try m.nameItem(m.spaces.items[m.spaces.items.len - 1], name);
        try m.addBaseLayer(sid);
        const parent: Parent = .{ .space = sid };
        // The flow's tracks before this page's: its body tracks go after
        // the last body track of an earlier page.
        const fi = m.flowIndex(ar.flow).?;
        var at: usize = 0;
        var tracks_it = m.flows.items[fi].trackIds();
        while (tracks_it.next()) |tid| if (m.trackById(tid)) |t| switch (t.parent) {
            .space => |ps| if (m.spaces.items[ps].page) |pg| {
                if (pg.article == ar.id and pg.number < number) at = tracks_it.index;
            },
            else => {},
        };
        const al = m.arena.child_allocator;
        const regions = try al.dupe(TileRegion, m.spaces.items[li].regions.items);
        defer al.free(regions);
        for (regions) |r| {
            const ri = try m.addRegion(parent, m.nameOf(r), r, m.posOf(r));
            if (r.body) {
                try m.assignTrack(parent, ri, ar.flow, at);
                at += 1;
                continue;
            }
            // Furniture: the layout track's text, its fields filled.
            try m.fillFurniture(ar, number, r.flow, m.regionsIn(parent)[ri].flow);
        }
        m.revision += 1;
    }

    /// Article `ar`'s overview made again: an inset of each page, side by
    /// side, pages after the first in spreads when it is facing.
    fn makeOverview(m: *Model, ar: Article) Error!void {
        const si = m.overviewOf(ar.id) orelse blk: {
            const sid = m.spaces.items.len;
            var nb: [160]u8 = undefined;
            const name = std.fmt.bufPrint(&nb, "{s}: pages", .{ar.name}) catch "Pages";
            _ = try m.adopt("spaces", .{ .id = m.newId(), .pages_of = ar.id });
            try m.nameItem(m.spaces.items[m.spaces.items.len - 1], name);
            try m.addBaseLayer(sid);
            break :blk sid;
        };
        m.spaces.items[si].views.clearRetainingCapacity();
        const al = m.arena.child_allocator;
        const pages = try m.articlePages(al, ar.id);
        defer al.free(pages);
        const gap = 12.0;
        for (pages, 1..) |got, number| {
            const pi = got orelse continue;
            const b = m.spaces.items[pi].bound orelse continue;
            const w = b.width();
            const n: f64 = @floatFromInt(number);
            // Facing: page 1 alone on the right; then 2-3, 4-5 as spreads.
            const x = if (ar.facing) blk: {
                const spread = @floor(n / 2);
                const left = @as(u32, @intCast(number)) % 2 == 0;
                break :blk spread * (2 * w + gap) + (if (left) 0 else w);
            } else (n - 1) * (w + gap);
            var nb: [64]u8 = undefined;
            const vuid = CoreId.fresh();
            try m.setPlace(vuid, .{ .x = x, .y = 0 });
            try m.setName(vuid, std.fmt.bufPrint(&nb, "Page {d}", .{number}) catch "Page");
            try m.spaces.items[si].views.append(m.a(), .{ .id = vuid, .source = m.spaces.items[pi].id, .window = b });
        }
        m.revision += 1;
    }

    pub fn addFlow(m: *Model, name: []const u8) Error!ObjectId {
        const fi = try m.newFlow(name, .none);
        m.flows.items[fi].first_order = true;
        m.revision += 1;
        return m.flows.items[fi].id;
    }

    /// Makes flow `id` first-order (an object of its own, listed under
    /// Flows, kept when empty), or a track's own again.
    /// The markup language of track `region`'s flow (LaTeX without one).
    pub fn markupOf(m: *const Model, parent: Parent, region: usize) Markup {
        return if (m.trackFlow(parent, region)) |f| f.markup else .latex;
    }

    /// Flow `id`'s entry style, set while it holds no text (as it is
    /// made): once written, changing it would be a translation (Mnemopyx,
    /// 2026-12-15), so it is refused.
    pub fn setFlowMarkup(m: *Model, id: ObjectId, markup: Markup) Error!void {
        const f = try m.flowById(id);
        if (f.markup == markup) return;
        for (f.items.items) |it| if (it.what == .run and it.what.run.content.len > 0) return error.FlowHasText;
        f.markup = markup;
        m.revision += 1;
    }

    pub fn setFlowFirstOrder(m: *Model, id: ObjectId, first_order: bool) Error!void {
        const f = try m.flowById(id);
        f.first_order = first_order;
        m.tidyFlows();
        m.revision += 1;
    }

    /// The own space (workspace) of flow `id`, if it has one.
    pub fn galleyOf(m: *const Model, id: ObjectId) ?usize {
        if (id == .none) return null;
        for (m.spaces.items, 0..) |sp, i| if (sp.galley == id) return i;
        return null;
    }

    /// The galley's width, mm: a reading measure.
    pub const galley_width = 120.0;

    /// Flow `id`'s own space, its workspace, made if it has none: one
    /// galley, a column of rows `galley_width` wide at its origin, set in
    /// the flow's style, showing the whole flow (a reading placement:
    /// `isReading`). Returns the space's index.
    /// `style` and `pitch` (its line pitch, mm) size it.
    pub fn galleySpace(m: *Model, id: ObjectId, style: StyleId, pitch: f64) Error!usize {
        const fi = m.flowIndex(id) orelse return error.NoSuchObject;
        if (m.galleyOf(id)) |si| return si;
        if (m.styleIndex(style) == null) return error.NoSuchStyle;
        if (!(pitch > 0)) return error.BadSize;
        const f = m.flows.items[fi];
        const sid = m.spaces.items.len;
        _ = try m.adopt("spaces", .{ .id = m.newId(), .galley = id });
        try m.nameItem(m.spaces.items[m.spaces.items.len - 1], f.name);
        // Content alone (the owner, 2026-12-05): none of the editor's
        // layers (grid, axes, checks, construction, flow marks).
        for (std.enums.values(Overlay)) |w| {
            const o = &m.spaces.items[sid].overlays;
            var st = o.get(w);
            st.shown = false;
            o.set(w, st);
        }
        try m.addBaseLayer(sid);
        const ri = try m.addTracks(.{ .space = sid }, .{ .name = "Galley", .origin = .{ .x = 0, .y = 0 }, .kind = .region, .style = style, .count = 400, .length = galley_width / pitch, .pitch = pitch });
        // Not a flow of its own: a reading of this one.
        const r = &m.spaces.items[sid].regions.items[ri];
        const made = r.flow;
        r.flow = id;
        if (m.flowIndex(made)) |mi| _ = m.flows.orderedRemove(mi);
        m.revision += 1;
        return sid;
    }

    /// Renames flow `id`.
    pub fn renameFlow(m: *Model, id: ObjectId, name: []const u8) Error!void {
        const fi = m.flowIndex(id) orelse return error.NoSuchObject;
        m.flows.items[fi].name = try m.a().dupe(u8, name);
        m.revision += 1;
    }

    /// Assigns track `region` of `panel` to flow `id`, at `position` among
    /// its tracks (null: after the last); to its own flow, it moves within
    /// it. The flow it leaves keeps its content, going on from its next
    /// track; left with none, it keeps its text unplaced, or goes when it
    /// held none. A flow's tracks all run the same way.
    pub fn assignTrack(m: *Model, parent: Parent, region: usize, id: ObjectId, position: ?usize) Error!void {
        if (!m.hasParent(parent) or region >= m.regionsIn(parent).len) return error.NoSuchRow;
        if (m.isReading(parent, region)) return error.BadJoin;
        const to = m.flowIndex(id) orelse return error.NoSuchObject;
        const r = m.regionsIn(parent)[region];
        var track_it2 = m.flows.items[to].trackIds();
        while (track_it2.next()) |tid| if (tid != r.id) if (m.trackById(tid)) |t| {
            if (m.trackPtr(t).major() != r.major()) return error.BadJoin;
        };
        // Out of the flow it is in.
        if (m.trackFlowIndex(parent, region)) |from| {
            const k = m.flowPosition(parent, region).?;
            m.flowRemoveTrack(from, k);
        }
        const count = m.flows.items[to].trackCount();
        const at = @min(position orelse count, count);
        try m.flowInsertTracks(to, at, &.{r.id});
        m.regionsIn(parent)[region].flow = id;
        m.tidyFlows();
        m.revision += 1;
    }

    /// Takes track `region` of `panel` out of its flow, which keeps its
    /// content (unplaced, if this was its only track); the track gets a
    /// new flow of its own, empty. Not for a track alone in an empty flow.
    pub fn detachTrack(m: *Model, parent: Parent, region: usize) Error!void {
        if (!m.hasParent(parent) or region >= m.regionsIn(parent).len) return error.NoSuchRow;
        if (m.isReading(parent, region)) return error.BadJoin;
        const f = m.trackFlow(parent, region) orelse return error.BadJoin;
        if (f.trackCount() <= 1 and f.items.items.len == 0) return error.BadJoin;
        const fi = m.trackFlowIndex(parent, region).?;
        m.flowRemoveTrack(fi, m.flowPosition(parent, region).?);
        const r = &m.regionsIn(parent)[region];
        const ni = try m.newFlow(m.nameOf(r), r.id);
        m.flows.items[ni].indent = m.flows.items[fi].indent;
        m.regionsIn(parent)[region].flow = m.flows.items[ni].id;
        m.revision += 1;
    }

    /// Places the paragraphs of flow `from` from the one holding item
    /// `lo` to the one holding item `hi` (indices) in content layout
    /// `target` (Mnemopyx, 2026-12-19): the flow is the content's source,
    /// the layout its presentation; the paragraphs reflow through its
    /// rows (a single track: its one line) as an article's do through
    /// its pages. The layout gets a flow of its own (out of any flow it
    /// ran) and leaves any other placement. Returns the placement's ID.
    pub fn placeFlowRange(m: *Model, from: ObjectId, lo: usize, hi: usize, target: ObjectId) Error!ObjectId {
        const fi = m.flowIndex(from) orelse return error.NoSuchObject;
        const items = m.flows.items[fi].items.items;
        if (items.len == 0) return error.NoSuchItem;
        const ia = @min(@min(lo, hi), items.len - 1);
        const ib = @min(@max(lo, hi), items.len - 1);
        const first = items[ia].id;
        const last = items[ib].id;
        if (first == .none or last == .none) return error.NoSuchItem;
        _ = paraSpan(items, first, last) orelse return error.NoSuchItem;
        const t = m.trackById(target) orelse return error.NoSuchTrack;
        if (m.isReading(t.parent, t.region) or m.trackFlowIndex(t.parent, t.region) == fi) return error.BadJoin;
        var k: usize = 0;
        while (k < m.flow_placements.items.len) {
            if (m.flow_placements.items[k].target == target) _ = m.flow_placements.orderedRemove(k) else k += 1;
        }
        if (m.trackFlow(t.parent, t.region)) |f| if (f.trackCount() > 1) try m.detachTrack(t.parent, t.region);
        const id = m.newId();
        try m.flow_placements.append(m.a(), .{ .id = id, .flow = from, .first = first, .last = last, .target = target });
        m.revision += 1;
        try m.syncFlowPlacements();
        return id;
    }

    /// Takes placement `id` away; its tracks keep the text they show, as
    /// their own.
    pub fn removeFlowPlacement(m: *Model, id: ObjectId) Error!void {
        for (m.flow_placements.items, 0..) |pl, k| if (pl.id == id) {
            _ = m.flow_placements.orderedRemove(k);
            m.revision += 1;
            return;
        };
        return error.NoSuchObject;
    }

    /// The placement filling content layout `id`, if any.
    pub fn placementOf(m: *const Model, id: ObjectId) ?usize {
        for (m.flow_placements.items, 0..) |pl, k| if (pl.target == id) return k;
        return null;
    }

    /// Whether placement `k` has lost its flow or an end of its range.
    pub fn placementBroken(m: *const Model, k: usize) bool {
        const pl = m.flow_placements.items[k];
        const fi = m.flowIndex(pl.flow) orelse return true;
        return paraSpan(m.flows.items[fi].items.items, pl.first, pl.last) == null;
    }

    /// The items `[lo, hi)` of the whole paragraphs from the one holding
    /// item `first` to the one holding `last`; null if either is gone.
    fn paraSpan(items: []const Item, first: CoreId, last: CoreId) ?struct { lo: usize, hi: usize } {
        var fa: ?usize = null;
        var fb: ?usize = null;
        for (items, 0..) |it, k| {
            if (it.id == first) fa = k;
            if (it.id == last) fb = k;
        }
        var lo = @min(fa orelse return null, fb orelse return null);
        var hi = @max(fa.?, fb.?);
        // A separator chosen belongs to the paragraph it ends.
        while (lo > 0 and items[lo - 1].what != .paragraph) lo -= 1;
        while (hi < items.len and items[hi].what != .paragraph) hi += 1;
        return .{ .lo = lo, .hi = hi };
    }

    /// Writes every placement's paragraphs into its content layout's
    /// flow, as sheets write their cells into text holders: made from
    /// the source flow, so undoing an edit there gives it back exactly.
    /// Run after every action.
    pub fn syncFlowPlacements(m: *Model) Error!void {
        for (m.flow_placements.items) |pl| {
            const fi = m.flowIndex(pl.flow) orelse continue;
            const span = paraSpan(m.flows.items[fi].items.items, pl.first, pl.last) orelse continue;
            try m.writePlaced(fi, pl.target, span.lo, span.hi);
        }
    }

    /// Track `track`'s flow made items `[lo, hi)` of flow `fi` (tiles
    /// left out: a tile is in one flow), in its entry style, starting in
    /// the kind and paragraph style of the paragraph `lo` starts.
    fn writePlaced(m: *Model, fi: usize, track: ObjectId, lo: usize, hi: usize) Error!void {
        const t = m.trackById(track) orelse return;
        const ti = m.trackFlowIndex(t.parent, t.region) orelse return;
        if (ti == fi or m.flows.items[ti].trackCount() > 1) return;
        const src = m.flows.items[fi].items.items[lo..hi];
        const sf = m.flows.items[fi];
        const kind: ParaKind = if (lo > 0 and sf.items.items[lo - 1].what == .paragraph) sf.items.items[lo - 1].what.paragraph.kind else sf.first_kind;
        const para: ?ParaId = if (lo > 0 and sf.items.items[lo - 1].what == .paragraph) sf.items.items[lo - 1].what.paragraph.style else sf.paragraph;
        const markup = sf.markup;
        const dst = m.flows.items[ti];
        same: {
            if (dst.markup != markup or dst.first_kind != kind or !std.meta.eql(dst.paragraph, para)) break :same;
            var n: usize = 0;
            for (src) |it| {
                if (it.what == .tile) continue;
                if (n >= dst.items.items.len) break :same;
                if (!placedEql(it, dst.items.items[n])) break :same;
                n += 1;
            }
            if (n == dst.items.items.len) return;
        }
        var out: std.ArrayList(Item) = .empty;
        for (src) |it| {
            if (it.what == .tile) continue;
            var c = it;
            c.id = .none;
            if (c.what == .run) c.what.run.content = try m.a().dupe(u8, it.what.run.content);
            try out.append(m.a(), c);
        }
        dst.items = out;
        dst.markup = markup;
        dst.first_kind = kind;
        dst.paragraph = para;
        m.revision += 1;
    }

    fn placedEql(x: Item, b: Item) bool {
        if (std.meta.activeTag(x.what) != std.meta.activeTag(b.what)) return false;
        return switch (x.what) {
            .run => |r| r.style == b.what.run.style and r.equation == b.what.run.equation and std.meta.eql(r.marks, b.what.run.marks) and std.mem.eql(u8, r.content, b.what.run.content),
            .paragraph => |p| std.meta.eql(p, b.what.paragraph),
            .table => |tb| std.meta.eql(tb.cells.ptr, b.what.table.cells.ptr) and tb.cells.len == b.what.table.cells.len,
            .hard_break => true,
            .tile => false,
        };
    }

    /// Removes flow `id` and its content (its tiles too, unless in another
    /// flow); each of its tracks gets a new flow of its own, empty.
    pub fn removeFlow(m: *Model, id: ObjectId) Error!void {
        const fi = m.flowIndex(id) orelse return error.NoSuchObject;
        if (m.galleyOf(id)) |si| _ = m.spaces.orderedRemove(si);
        const gone = m.flows.orderedRemove(fi);
        for (gone.items.items) |item| if (item.tileOf()) |tid| {
            if (!m.tileInFlows(tid) and m.tileIndex(tid) != null) m.tile(tid).removed = true;
        };
        var track_it3 = gone.trackIds();
        while (track_it3.next()) |tid| if (m.trackById(tid)) |t| {
            const r = m.trackPtr(t);
            const ni = try m.newFlow(m.nameOf(r), r.id);
            m.flows.items[ni].indent = gone.indent;
            m.trackPtr(t).flow = m.flows.items[ni].id;
        };
        m.revision += 1;
    }

    /// Flow `id`, to change.
    pub fn flowById(m: *Model, id: ObjectId) Error!*Flow {
        return m.flows.items[m.flowIndex(id) orelse return error.NoSuchObject];
    }

    /// Records that text was imported into flow `id` from `src`.
    pub fn addFlowSource(m: *Model, id: ObjectId, src: FlowSource) Error!void {
        const f = try m.flowById(id);
        try f.sources.append(m.a(), .{ .uri = try m.a().dupe(u8, src.uri), .sha256 = try m.a().dupe(u8, src.sha256), .imported = src.imported });
        m.revision += 1;
    }

    /// Inserts `item` (a run, a hard break or a paragraph separator; not a
    /// tile) at position `index` of flow `id` (null: its end), whether or
    /// not it has tracks.
    pub fn placeInFlow(m: *Model, id: ObjectId, index: ?usize, item: Item) Error!void {
        if (item.what == .tile) return error.NoSuchItem;
        if (item.what == .paragraph) if (item.what.paragraph.style) |ps| if (m.paraIndex(ps) == null) return error.NoSuchStyle;
        const f = try m.flowById(id);
        const at = index orelse f.items.items.len;
        if (at > f.items.items.len) return error.NoSuchItem;
        var it = item;
        if (it.what == .run) it.what.run.content = try m.a().dupe(u8, it.what.run.content);
        try f.items.insert(m.a(), at, it);
        m.revision += 1;
    }

    /// As `insertBreak`, in flow `id`: a hard break at `index`, and the
    /// flow's indent after it. How many items went in.
    pub fn insertBreakIn(m: *Model, id: ObjectId, index: usize) Error!usize {
        try m.placeInFlow(id, index, .{ .what = .hard_break });
        const f = try m.flowById(id);
        if (!(f.indent > 0)) return 1;
        // A blank as long as the indent, running the flow's way.
        var major: Major = .row;
        var track_it4 = f.trackIds();
        while (track_it4.next()) |tid| if (m.trackById(tid)) |t| {
            major = m.trackPtr(t).major();
            break;
        };
        const blank = try m.blankPrototype();
        var buf: [64]u8 = undefined;
        const tile_id = try m.addTile(.{
            .designator = m.nextDesignator(&buf, "B"),
            .prototype = blank,
            .w = if (major == .row) f.indent else 1,
            .h = if (major == .row) 1 else f.indent,
        });
        const g = try m.flowById(id);
        try g.items.insert(m.a(), index + 1, .{ .what = .{ .tile = tile_id } });
        m.revision += 1;
        return 2;
    }

    /// As `setParagraphAt`, in flow `id`.
    pub fn setParagraphAtIn(m: *Model, id: ObjectId, index: usize, style: ?ParaId) Error!void {
        if (style) |ps| if (m.paraIndex(ps) == null) return error.NoSuchStyle;
        const f = try m.flowById(id);
        var k = @min(index, f.items.items.len);
        while (k > 0) {
            k -= 1;
            if (f.items.items[k].what == .paragraph) {
                f.items.items[k].what.paragraph.style = style;
                m.revision += 1;
                return;
            }
        }
        f.paragraph = style;
        m.revision += 1;
    }

    /// As `setParaKindAt`, in flow `id`: the paragraph holding position
    /// `index` made of kind `kind`.
    pub fn setParaKindAtIn(m: *Model, id: ObjectId, index: usize, kind: ParaKind) Error!void {
        const f = try m.flowById(id);
        var k = @min(index, f.items.items.len);
        while (k > 0) {
            k -= 1;
            if (f.items.items[k].what == .paragraph) {
                f.items.items[k].what.paragraph.kind = kind;
                m.revision += 1;
                return;
            }
        }
        f.first_kind = kind;
        m.revision += 1;
    }

    /// The kind of the paragraph holding position `index` of flow `id`.
    pub fn paraKindAtIn(m: *const Model, id: ObjectId, index: usize) ParaKind {
        const fi = m.flowIndex(id) orelse return .body;
        const f = m.flows.items[fi];
        var k = @min(index, f.items.items.len);
        while (k > 0) {
            k -= 1;
            if (f.items.items[k].what == .paragraph) return f.items.items[k].what.paragraph.kind;
        }
        return f.first_kind;
    }

    /// The pitch of flow `id`'s first track, if it has one, mm.
    pub fn flowPitch(m: *const Model, id: ObjectId) ?f64 {
        const fi = m.flowIndex(id) orelse return null;
        var track_it5 = m.flows.items[fi].trackIds();
        while (track_it5.next()) |tid| if (m.trackById(tid)) |t| return m.regionsIn(t.parent)[t.region].pitch;
        return null;
    }

    /// Sheet `id` made again from `csv` (its source's text: an
    /// extension's file, `addSheetCsv`), `source` recorded; its name and
    /// ID kept, its merges dropped. A reference sheet can't be (`Sealed`).
    pub fn reloadSheetCsv(m: *Model, id: ObjectId, csv: []const u8, source: []const u8) Error!void {
        const sh = try m.sheetById(id);
        if (sh.readOnly()) return error.Sealed;
        const al = m.arena.child_allocator;
        var t = datasheets_.parse(al, csv) catch return error.BadValue;
        defer t.deinit(al);
        sh.grid = .empty;
        sh.cells = .{};
        sh.width = 0;
        sh.formats = .empty;
        try m.fillSheet(sh, &t);
        sh.sources = .empty;
        if (source.len > 0) try sh.sources.append(m.a(), .{ .uri = try m.a().dupe(u8, source) });
        m.revision += 1;
        try m.syncSheets();
    }

    /// Whether sheet `sh` holds what `csv` makes (its titles, names and
    /// cells; formats from the header): unchanged since it was imported.
    pub fn sheetMatchesCsv(m: *const Model, sh: *const LegendSheet, csv: []const u8) bool {
        const al = m.arena.child_allocator;
        var t = datasheets_.parse(al, csv) catch return false;
        defer t.deinit(al);
        if (sh.columnCount() != t.columns.len or sh.dataRows().len != t.rows.len) return false;
        if (sh.grid.items.len == 0 or !std.mem.eql(u8, sh.gridCell(0, 0), t.name_title)) return false;
        var buf: [256]u8 = undefined;
        for (t.columns, 0..) |c, i| {
            if (!std.meta.eql(sh.measure(i), c.measure)) return false;
            var fba = std.heap.FixedBufferAllocator.init(&buf);
            const want = titleWithUnit(fba.allocator(), c.name, c.measure) catch return false;
            if (!std.mem.eql(u8, sh.title(i), want)) return false;
        }
        for (t.rows, 0..) |r, ri| {
            if (!std.mem.eql(u8, sh.key(ri), r[0])) return false;
            for (r[1..], 0..) |cell, i| if (!std.mem.eql(u8, sh.dataCell(ri, i), cell)) return false;
        }
        // Nothing past the CSV's columns.
        var it = sh.eachCell();
        while (it.next()) |e| if (e.row > 0 and e.row <= t.rows.len and e.col > t.columns.len and e.cell.text().len > 0) return false;
        return true;
    }

    /// Inserts item `item` at position `index` of a track's flow (0
    /// before the first item; null for the end). Its tile, if any, must
    /// already exist.
    pub fn place(m: *Model, parent: Parent, region: usize, index: ?usize, item: Item) Error!void {
        const items = m.flow(parent, region);
        const at = index orelse items.items.len;
        if (at > items.items.len) return error.NoSuchItem;
        var it = item;
        if (it.what == .run) it.what.run.content = try m.a().dupe(u8, it.what.run.content);
        if (it.what == .table) it.what.table = try it.what.table.dupe(m.a());
        try items.insert(m.a(), at, it);
        m.revision += 1;
    }

    /// Inserts a new tile made from `prototype` at position `index` of a
    /// track's flow: `along` u long in the track's direction and the
    /// prototype's smallest size across. Returns it.
    pub fn insertTile(m: *Model, parent: Parent, region: usize, index: usize, prototype: PrototypeId, along: f64) Error!TileId {
        if (m.protoIndex(prototype) == null) return error.NoSuchPrototype;
        if (index > m.flow(parent, region).items.len) return error.NoSuchItem;
        const major = m.regionsIn(parent)[region].major();
        const across = m.proto(prototype).smallest(major, .across);
        var buf: [64]u8 = undefined;
        const id = try m.addTile(.{
            .designator = m.nextDesignator(&buf, "T"),
            .prototype = prototype,
            .w = if (major == .row) along else across,
            .h = if (major == .row) across else along,
        });
        try m.place(parent, region, index, .{ .what = .{ .tile = id } });
        return id;
    }

    /// Whether flow item `k` and the one after it are in one group: bound
    /// by hand (see `Item.bind`), or a letter tile followed by anything but
    /// a break, a space or a blank (see `TilePrototype.letter`).
    pub fn bound(m: *const Model, items: []const Item, k: usize) bool {
        if (k + 1 >= items.len) return false;
        const item = items[k];
        const next = items[k + 1];
        if (item.binds(next)) return true;
        const id = item.tileOf() orelse return false;
        if (!m.proto(m.tileConst(id).prototype).letter) return false;
        return switch (next.what) {
            .hard_break, .paragraph, .table => false,
            .run => true,
            .tile => |nid| blk: {
                const np = m.proto(m.tileConst(nid).prototype).*;
                break :blk !np.spacer;
            },
        };
    }

    /// The built-in Blank prototype, made the first time it is asked for:
    /// a spacer of any size, kept at soft breaks, in its track's unit.
    pub fn blankPrototype(m: *Model) Error!PrototypeId {
        if (m.blank_prototype) |id| return id;
        // Tiles default to the first prototype: keep that a plain one, not
        // Blank.
        if (m.prototypes.items.len == 0) _ = try m.addPrototype("Plain", .{});
        const id = try m.addPrototype("Blank", .{
            .expand = .{ .horizontal = true, .vertical = true },
            .spacer = true,
        });
        m.blank_prototype = id;
        return id;
    }

    /// Inserts a blank, a tile of the built-in Blank prototype, `length` u
    /// long (in the track's unit) at position `index` of a track. Returns it.
    pub fn insertBlank(m: *Model, parent: Parent, region: usize, index: usize, length: f64) Error!TileId {
        if (!(length > 0)) return error.BadSize;
        if (index > m.flow(parent, region).items.len) return error.NoSuchItem;
        const blank = try m.blankPrototype();
        const major = m.regionsIn(parent)[region].major();
        var buf: [64]u8 = undefined;
        const id = try m.addTile(.{
            .designator = m.nextDesignator(&buf, "B"),
            .prototype = blank,
            .w = if (major == .row) length else 1,
            .h = if (major == .row) 1 else length,
        });
        try m.place(parent, region, index, .{ .what = .{ .tile = id } });
        return id;
    }

    /// Inserts a hard break at position `index` of a track: what follows
    /// starts the next segment. With the track's indent set, a blank that
    /// long follows it. Returns how many items went in (1, or 2).
    pub fn insertBreak(m: *Model, parent: Parent, region: usize, index: usize) Error!usize {
        try m.place(parent, region, index, .{ .what = .hard_break });
        const indent = m.trackIndent(parent, region);
        if (!(indent > 0)) return 1;
        _ = try m.insertBlank(parent, region, index + 1, indent);
        return 2;
    }

    // Constraints -----------------------------------------------------------

    /// Adds constraint `c` (its ends checked: one axis, objects that
    /// exist). The history then solves, moving what it constrains into
    /// place. Returns its ID.
    pub fn addConstraint(m: *Model, c: Constraint) Error!ObjectId {
        if (c.a.object == .none) return error.BadConstraint;
        if (c.a.feature.vertical() != c.b.feature.vertical()) return error.BadConstraint;
        if (!std.math.isFinite(c.value)) return error.BadConstraint;
        // Equal sizes with no difference: peers, as a set (`addEqualSet`).
        if (c.kind == .equal_size and c.value == 0 and c.driving and c.b.object != .none and c.b.object != c.a.object and c.peers.items.len == 0)
            return m.addEqualSet(&.{ c.b.object, c.a.object }, c.a.feature.vertical());
        var out = c;
        // A signed value given: its sign is the side.
        if (out.value < 0) {
            out.value = -out.value;
            out.side = -out.side;
        }
        out.id = m.newId();
        try m.constraints.append(m.a(), out);
        m.revision += 1;
        return out.id;
    }

    fn constraintIndex(m: *const Model, id: ObjectId) ?usize {
        for (m.constraints.items, 0..) |c, i| if (c.id == id) return i;
        return null;
    }

    /// Sets constraint `id`'s value: what it constrains moves to match.
    /// Never negative (its side stays as it is).
    pub fn setConstraintValue(m: *Model, id: ObjectId, value: f64) Error!void {
        if (!std.math.isFinite(value) or value < 0) return error.BadConstraint;
        const i = m.constraintIndex(id) orelse return error.NoSuchObject;
        m.constraints.items[i].value = value;
        m.revision += 1;
    }

    /// Makes constraint `id` driving or a reference. Made driving, it holds
    /// `value` on `side` (what it measures now, so nothing moves).
    pub fn setConstraintDriving(m: *Model, id: ObjectId, driving: bool, value: f64, side: f64) Error!void {
        if (!std.math.isFinite(value) or value < 0) return error.BadConstraint;
        const i = m.constraintIndex(id) orelse return error.NoSuchObject;
        const c = &m.constraints.items[i];
        c.driving = driving;
        if (driving) {
            c.value = value;
            c.side = if (side < 0) -1 else 1;
        }
        m.revision += 1;
    }

    /// Places constraint `id`'s dimension (where it is drawn only).
    pub fn setConstraintPlace(m: *Model, id: ObjectId, at: ConstraintPlace) Error!void {
        if (!std.math.isFinite(at.offset) or !std.math.isFinite(at.text)) return error.BadConstraint;
        const i = m.constraintIndex(id) orelse return error.NoSuchObject;
        m.constraints.items[i].place = at;
        m.revision += 1;
    }

    pub fn removeConstraint(m: *Model, id: ObjectId) Error!void {
        const i = m.constraintIndex(id) orelse return error.NoSuchObject;
        _ = m.constraints.orderedRemove(i);
        m.revision += 1;
    }

    /// Holds the sizes of `members` (two or more objects) equal on one
    /// axis (heights when `vertical`), as peers: one constraint over them
    /// all, no member a reference (see `Constraint.peers`). The first
    /// member sets the starting size (the owner, 2026-11-26). A set on
    /// that axis sharing a member, or an equal pair, joins it, so a
    /// member is in one set per axis. Returns the set's ID.
    pub fn addEqualSet(m: *Model, members: []const ObjectId, vertical: bool) Error!ObjectId {
        var list: std.ArrayList(ObjectId) = .empty;
        for (members) |id| {
            if (id == .none) return error.BadConstraint;
            if (std.mem.indexOfScalar(ObjectId, list.items, id) == null) try list.append(m.a(), id);
        }
        if (list.items.len < 2) return error.BadConstraint;
        const f: Feature = if (vertical) .bottom else .left;
        const id = m.newId();
        try m.constraints.append(m.a(), .{ .id = id, .kind = .equal_size, .a = .{ .feature = f }, .b = .{ .feature = f }, .peers = list });
        _ = try m.foldEqualSets();
        m.revision += 1;
        // The set it was folded into (the first among those it met): its
        // size set again by the first chosen.
        for (m.constraints.items) |*c| if (c.isSet() and c.a.feature.vertical() == vertical and c.names(members[0])) {
            const k = std.mem.indexOfScalar(ObjectId, c.peers.items, members[0]).?;
            std.mem.rotate(ObjectId, c.peers.items[0 .. k + 1], k);
            c.shared = -1;
            return c.id;
        };
        return id;
    }

    /// Takes object `object` out of set `id` of equal sizes: the rest stay
    /// equal (with one left, the set goes).
    pub fn removeConstraintMember(m: *Model, id: ObjectId, object: ObjectId) Error!void {
        const i = m.constraintIndex(id) orelse return error.NoSuchObject;
        const c = &m.constraints.items[i];
        if (!c.isSet()) return error.BadConstraint;
        const k = std.mem.indexOfScalar(ObjectId, c.peers.items, object) orelse return error.NoSuchObject;
        _ = c.peers.orderedRemove(k);
        // Members removed before are dropped with it.
        var w: usize = 0;
        for (c.peers.items) |x| if (m.spaceOfId(x) != null) {
            c.peers.items[w] = x;
            w += 1;
        };
        c.peers.shrinkRetainingCapacity(w);
        if (c.peers.items.len < 2) _ = m.constraints.orderedRemove(i);
        m.revision += 1;
    }

    /// Equal sizes as sets of peers: each driving equal pair (an older
    /// file's, held to a reference with no difference) and each set
    /// sharing a member with another on its axis made one set, in the
    /// place of the first, its members in the order met (so the first
    /// chosen stays first). A pair with a difference stays a pair.
    /// Whether anything was folded.
    pub fn foldEqualSets(m: *Model) Allocator.Error!bool {
        var folded = false;
        const foldable = struct {
            fn f(c: Constraint) bool {
                if (c.kind != .equal_size or !c.driving) return false;
                if (c.isSet()) return true;
                return c.value == 0 and c.a.object != .none and c.b.object != .none and c.a.object != c.b.object;
            }
        }.f;
        var i: usize = 0;
        while (i < m.constraints.items.len) : (i += 1) {
            if (!foldable(m.constraints.items[i])) continue;
            const v = m.constraints.items[i].a.feature.vertical();
            // Made a set: a pair's reference first, as it set the size.
            if (!m.constraints.items[i].isSet()) {
                folded = true;
                const c = &m.constraints.items[i];
                try c.peers.append(m.a(), c.b.object);
                try c.peers.append(m.a(), c.a.object);
                const f: Feature = if (v) .bottom else .left;
                c.a = .{ .feature = f };
                c.b = .{ .feature = f };
                c.value = 0;
                c.side = 1;
            }
            // Whatever shares a member joins it, until nothing more does.
            var grew = true;
            while (grew) {
                grew = false;
                var j: usize = i + 1;
                while (j < m.constraints.items.len) {
                    const o = m.constraints.items[j];
                    if (!foldable(o) or o.a.feature.vertical() != v) {
                        j += 1;
                        continue;
                    }
                    var buf: [2]ObjectId = undefined;
                    const theirs: []const ObjectId = if (o.isSet()) o.peers.items else blk: {
                        buf = .{ o.b.object, o.a.object };
                        break :blk &buf;
                    };
                    const set = &m.constraints.items[i];
                    const meets = for (theirs) |x| {
                        if (std.mem.indexOfScalar(ObjectId, set.peers.items, x) != null) break true;
                    } else false;
                    if (!meets) {
                        j += 1;
                        continue;
                    }
                    for (theirs) |x| if (std.mem.indexOfScalar(ObjectId, set.peers.items, x) == null) try set.peers.append(m.a(), x);
                    _ = m.constraints.orderedRemove(j);
                    grew = true;
                    folded = true;
                }
            }
        }
        return folded;
    }

    /// Designates object `id`'s object origin. Nothing moves.
    pub fn setObjectOrigin(m: *Model, id: ObjectId, at: OriginPoint) Error!void {
        for (m.panels.items) |*p| {
            if (p.id == id) {
                p.holds = at;
                m.revision += 1;
                return;
            }
            for (p.regions.items) |*r| if (r.id == id) {
                r.holds = at;
                m.revision += 1;
                return;
            };
            for (p.art.items) |*x| if (x.id == id) {
                x.holds = at;
                m.revision += 1;
                return;
            };
        }
        for (m.spaces.items) |s| for (s.images.items) |*im| if (im.id == id) {
            im.holds = at;
            m.revision += 1;
            return;
        };
        return error.NoSuchObject;
    }

    // Paragraphs ------------------------------------------------------------

    fn checkParagraph(p: ParagraphStyle) Error!void {
        for ([_]f64{ p.indent_start, p.indent_end, p.space_before, p.space_after, p.line_gap }) |v| if (!(v >= 0)) return error.BadSize;
        if (!std.math.isFinite(p.first)) return error.BadSize;
        for ([_]ParagraphRule{ p.rule_above, p.rule_below }) |r| {
            if (!std.math.isFinite(r.offset.value)) return error.BadSize;
            if (r.weight) |w| if (!(w.value > 0) or !std.math.isFinite(w.value)) return error.BadSize;
        }
    }

    /// The figure drawn over sketch `sketch` (its ID), if any.
    pub fn sketchFigure(m: *const Model, sketch: ObjectId) ?usize {
        if (sketch == .none) return null;
        // The drawing the editor works in, when it names one still there.
        if (m.sketchIndex(sketch)) |si| if (m.figureIndex(m.sketches.items[si].drawing)) |fi| {
            if (m.figures.items[fi].sketch == sketch) return fi;
        };
        return m.firstDrawing(sketch);
    }

    /// Sketch `sketch`'s first drawing (the one made first), if any.
    pub fn firstDrawing(m: *const Model, sketch: ObjectId) ?usize {
        if (sketch == .none) return null;
        for (m.figures.items, 0..) |f, i| if (f.sketch == sketch) return i;
        return null;
    }

    /// The drawing panel `panel` carries: its own choice, else its sketch's
    /// first.
    pub fn panelDrawing(m: *const Model, panel: usize) ?usize {
        const p = m.panels.items[panel];
        if (m.figureIndex(p.drawing)) |fi| if (m.figures.items[fi].sketch == p.sketch) return fi;
        return m.firstDrawing(p.sketch);
    }

    /// A new drawing over sketch `index` (empty), named `name`, made the
    /// one the editor inks in. Its index among the figures.
    pub fn addDrawing(m: *Model, index: usize, name: []const u8) Error!usize {
        const it = try m.sketchAt(index);
        const id = m.newId();
        try m.figures.append(m.a(), .{ .id = id, .paths = &.{}, .sketch = it.id });
        try m.nameItem(&m.figures.items[m.figures.items.len - 1], try m.a().dupe(u8, name));
        it.drawing = id;
        m.revision += 1;
        return m.figures.items.len - 1;
    }

    /// Makes drawing `drawing` (one over sketch `index`) the one the editor
    /// inks in.
    pub fn setSketchDrawing(m: *Model, index: usize, drawing: ObjectId) Error!void {
        const it = try m.sketchAt(index);
        const fi = m.figureIndex(drawing) orelse return error.NoSuchItem;
        if (m.figures.items[fi].sketch != it.id) return error.NoSuchItem;
        it.drawing = drawing;
        m.revision += 1;
    }

    /// Chooses which of its sketch's drawings panel `panel` carries.
    pub fn setPanelDrawing(m: *Model, panel: usize, drawing: ObjectId) Error!void {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        const p = &m.panels.items[panel];
        const fi = m.figureIndex(drawing) orelse return error.NoSuchItem;
        if (m.figures.items[fi].sketch != p.sketch) return error.NoSuchItem;
        p.drawing = drawing;
        try m.syncSketchPanelInk(panel);
        m.revision += 1;
    }

    /// Makes the paths of the figures drawn over sketch `sketch` (all of
    /// them when `.none`) from its geometry and their inks: each inked
    /// geometry one path, stroked in its style. Ink whose geometry or
    /// style is gone is left out.
    pub fn syncSketchFigures(m: *Model, sketch: ObjectId) Error!void {
        for (m.figures.items) |*f| {
            if (f.sketch == .none or (sketch != .none and f.sketch != sketch)) continue;
            const ski = m.sketchIndex(f.sketch) orelse continue;
            const item = m.sketches.items[ski];
            // Its placements follow what is accepted, so not while a draft
            // is open (its paths stay as they are then).
            const follow = item.accepted == null and m.figurePlaced(f.id);
            const was: Placed = if (follow) try m.placedBounds(f.*) else .{};
            f.paths = try m.figurePathsFrom(item.used(), f.*);
            if (follow) try m.followFigure(f.*, was);
            // The sketch editor's view of a pending draft.
            // The editor's view of a pending draft: the draft sketch, with
            // its pending marks.
            if (item.accepted != null or f.pending != null) {
                var d = f.*;
                if (f.pending) |p| {
                    d.inks = p.inks;
                    d.fills = p.fills;
                }
                f.draft = try m.figurePathsFrom(&item.sketch, d);
            } else f.draft = &.{};
        }
        for (m.panels.items, 0..) |pn, pi| {
            const own = pn.sketch != .none and (sketch == .none or pn.sketch == sketch);
            if (!own and !m.panelTilesDrawFrom(pi, sketch)) continue;
            try m.syncSketchPanelInk(pi);
        }
    }

    /// Whether a panel tile on panel `panel` is drawn from sketch `sketch`
    /// (any sketch, when `.none`).
    fn panelTilesDrawFrom(m: *const Model, panel: usize, sketch: ObjectId) bool {
        for (m.panels.items[panel].tiles.items) |pt| {
            const op = m.prototypeOf(pt.tile).on_panel orelse continue;
            if (sketch == .none or op.sketch == sketch) return true;
        }
        return false;
    }

    /// A figure's bounds and its ink's, as its placements were made from.
    const Placed = struct { bounds: geom.Box = .empty, ink: geom.Box = .empty };

    fn placedBounds(m: *Model, f: figure_.Figure) Error!Placed {
        return .{ .bounds = f.bounds(), .ink = figure_.inkBounds(try figure_.ink(m.a(), f, figure_tolerance)) };
    }

    /// Whether figure `id` is placed anywhere (in a space or on a panel).
    fn figurePlaced(m: *const Model, id: ObjectId) bool {
        for (m.spaces.items) |sp| for (sp.figure_places.items) |fp| {
            if (fp.figure == id) return true;
        };
        for (m.panels.items) |p| for (p.art.items) |x| {
            if (x.figure == id) return true;
        };
        return false;
    }

    /// Figure `f`'s placements made again after its drawing changed (a
    /// sketch's drawing, accepted): each keeps its scale, and what was at a
    /// point of the drawing stays where it was, so a sketch drawn in mm
    /// placed 1:1 stays 1:1 however its geometry grows or shrinks.
    fn followFigure(m: *Model, f: figure_.Figure, was: Placed) Error!void {
        const fi = m.figureIndex(f.id) orelse return;
        const now = try m.placedBounds(f);
        for (m.panels.items) |*p| for (p.art.items) |*x| {
            if (x.figure != f.id) continue;
            if (was.ink.isEmpty() or !(was.ink.width() > 0)) continue;
            var ab: geom.Box = .empty;
            for (x.shapes) |sh| ab = ab.join(sh.outline.bounds());
            const k = if (ab.isEmpty()) 1 else ab.width() / was.ink.width();
            if (now.ink.isEmpty() or !(now.ink.width() > 0)) {
                x.shapes = &.{};
                continue;
            }
            x.shapes = try m.figureShapes(fi, now.ink.width() * k);
            x.at = .{ .x = x.at.x + (now.ink.x0 - was.ink.x0) * k, .y = x.at.y + (now.ink.y0 - was.ink.y0) * k };
        };
        for (m.spaces.items) |sp| for (sp.figure_places.items) |*fp| {
            if (fp.figure != f.id) continue;
            if (was.bounds.isEmpty() or !(was.bounds.width() > 0) or now.bounds.isEmpty()) continue;
            const k = fp.w / was.bounds.width();
            const fat = m.posOf(fp);
            try m.setPlace(fp.id, .{ .x = fat.x + (now.bounds.x0 - was.bounds.x0) * k, .y = fat.y + (now.bounds.y0 - was.bounds.y0) * k });
            fp.w = @max(1e-6, now.bounds.width() * k);
            fp.h = now.bounds.height() * k;
            if (fp.border.kind == .dubins) {
                fp.border.path = try m.figureWrap(fi, fp.w, fp.margin, fp.border.radius);
                fp.border.made_w = fp.w;
            }
        };
        m.revision += 1;
    }

    /// The paths of figure `f`, drawn over sketch `sk`: its fills, then each
    /// inked geometry one path, stroked in its style.
    fn figurePathsFrom(m: *Model, sk: *const sketch_.Sketch, f: figure_.Figure) Error![]const figure_.Path {
        return m.figurePathsIn(m.a(), sk, f, &.{});
    }

    /// Figure `f`'s paths over sketch `sk`, allocated from `al`; a fill
    /// style naming a colour slot takes that slot's colour from `slots`.
    fn figurePathsIn(m: *const Model, al: Allocator, sk: *const sketch_.Sketch, f: figure_.Figure, slots: []const SlotColour) Error![]const figure_.Path {
        var paths: std.ArrayList(figure_.Path) = .empty;
        for (f.fills) |fill| {
            const si = m.fillStyleIndex(fill.style) orelse continue;
            const st = m.fill_styles.items[si];
            const region = try fillRegion(al, sk, fill, st.pattern);
            if (region.wires.len == 0) continue;
            const sub = try al.alloc(figure_.Subpath, region.wires.len);
            for (region.wires, sub) |c, *sp| sp.* = .{ .segments = c.segments, .closed = true };
            const fill_colour = if (st.slot.len > 0) for (slots) |sc| {
                if (std.mem.eql(u8, sc.name, st.slot)) break sc.color;
            } else st.color else st.color;
            var path: figure_.Path = .{ .subpaths = sub, .fill = fill_colour, .fill_rule = .evenodd };
            if (st.cutout) path.cutout = if (st.pattern == .solid) region.wires else (try fillRegion(al, sk, fill, .solid)).wires;
            if (st.pattern == .image) if (m.imageFileIndex(st.pattern.image.image)) |ii| {
                const im = m.image_files.items[ii];
                path.fill = im.tint;
                path.image = .{ .image = im.id, .uv = figure_.coverMap(region.bounds(), im.px_w, im.px_h, st.pattern.image), .bleed = @max(0, st.pattern.image.bleed), .tint = im.tint };
            };
            try paths.append(al, path);
        }
        // Each style's ink joined into runs (`Sketch.runs`), so a pen's
        // joins fall at the corners and its caps only at true ends.
        var styles: std.ArrayList(ObjectId) = .empty;
        for (f.inks) |ink| {
            for (styles.items) |st| {
                if (st == ink.style) break;
            } else try styles.append(al, ink.style);
        }
        for (styles.items) |style| {
            const si = m.strokeStyleIndex(style) orelse continue;
            var segs: std.ArrayList(geom.Segment) = .empty;
            for (f.inks) |ink| {
                if (ink.style != style or ink.geom >= sk.geometry.items.len) continue;
                try sketch_.pieces.appendSegments(sk, al, ink.piece(), &segs);
            }
            if (segs.items.len == 0) continue;
            const runs = try sketch_.Sketch.runs(al, segs.items);
            const sub = try al.alloc(figure_.Subpath, runs.len);
            for (runs, sub) |r, *sp| sp.* = .{ .segments = r.segments, .closed = r.closed };
            try paths.append(al, .{ .subpaths = sub, .stroke = m.stroke_styles.items[si].stroke });
        }
        try m.connectorPaths(al, sk, &paths);
        return paths.items;
    }

    /// The shapes a piece's sketch drawing makes (its fills and ink), over
    /// `sk` (the sketch solved for the piece), each fill naming a colour
    /// slot in that slot's colour from `slots`. Null when sketch `sketch`
    /// has no drawing.
    pub fn tileFigureShapes(m: *const Model, al: Allocator, sk: *const sketch_.Sketch, sketch: ObjectId, slots: []const SlotColour) Error!?[]const art_.Shape {
        const fi = m.sketchFigure(sketch) orelse return null;
        var f = m.figures.items[fi];
        f.paths = try m.figurePathsIn(al, sk, f, slots);
        return try figure_.ink(al, f, 0.01);
    }

    /// Sketch `sk`'s connections, drawn in their styles: each path
    /// stroked, and its ends marked.
    fn connectorPaths(m: *const Model, al: Allocator, sk: *const sketch_.Sketch, paths: *std.ArrayList(figure_.Path)) Error!void {
        for (sk.connectors.items, 0..) |c, ci| {
            var segs: std.ArrayList(geom.Segment) = .empty;
            if (m.strokeStyleIndex(m.connectorStyleOf(@enumFromInt(c.style)).stroke) == null) continue;
            const dirs = sketch_.connector.segments(sk, al, ci, &segs) catch continue;
            if (segs.items.len == 0) continue;
            const cs = m.connectorStyleOf(@enumFromInt(c.style));
            // Annotation (no stroke): not drawn.
            const stroke: figure_.Stroke = if (m.strokeStyleIndex(cs.stroke)) |i| m.stroke_styles.items[i].stroke else continue;
            // The line stops where each end's mark begins, so the two do
            // not overlap (a pen's cap poking past an arrow's tip).
            var line: std.ArrayList(geom.Segment) = .empty;
            try geom.trim.trimmed(al, segs.items, connectorMarkDepth(cs.start, cs.size, stroke), connectorMarkDepth(cs.end, cs.size, stroke), &line);
            if (line.items.len > 0) {
                const runs = try sketch_.Sketch.runs(al, line.items);
                const sub = try al.alloc(figure_.Subpath, runs.len);
                for (runs, sub) |r, *sp| sp.* = .{ .segments = r.segments, .closed = r.closed };
                try paths.append(al, .{ .subpaths = sub, .stroke = stroke });
            }
            const ends = [2]struct { mark: ConnectorEnd, p: geom.Point, th: f64 }{
                // Into the feature at the start, and on into the end, as
                // the path runs there.
                .{ .mark = cs.start, .p = segs.items[0].start(), .th = dirs.leave + std.math.pi },
                .{ .mark = cs.end, .p = segs.items[segs.items.len - 1].end(), .th = dirs.arrive },
            };
            for (ends) |e| {
                if (e.mark == .none) continue;
                if (try connectorMark(al, e.mark, e.p, e.th, cs.size, stroke)) |path| try paths.append(al, path);
            }
        }
    }

    /// How far back along its path from its end a connection's line stops
    /// for end mark `mark`: an arrow's base or a dot's edge, less half the
    /// pen so the line's end is under the mark (whatever its cap); half
    /// the pen for a bar, so a round or square cap stays within it.
    fn connectorMarkDepth(mark: ConnectorEnd, size: f64, stroke: figure_.Stroke) f64 {
        const half = stroke.width / 2;
        return switch (mark) {
            .none => 0,
            .arrow => size - @min(half, size / 4),
            .dot => size / 3 - @min(half, size / 6),
            .bar => half,
        };
    }

    /// A connection's end mark at `p`, pointing at angle `th` (radians).
    fn connectorMark(al: std.mem.Allocator, mark: ConnectorEnd, p: geom.Point, th: f64, size: f64, stroke: figure_.Stroke) Error!?figure_.Path {
        const d: geom.Point = .{ .x = @cos(th), .y = @sin(th) };
        const n: geom.Point = .{ .x = -d.y, .y = d.x };
        switch (mark) {
            .none => return null,
            .arrow => {
                // A closed head, a third as wide as long, its tip on `p`.
                const b: geom.Point = .{ .x = p.x - d.x * size, .y = p.y - d.y * size };
                const w = size / 3;
                const q = [3]geom.Point{ p, .{ .x = b.x + n.x * w, .y = b.y + n.y * w }, .{ .x = b.x - n.x * w, .y = b.y - n.y * w } };
                const segs = try al.alloc(geom.Segment, 3);
                for (0..3) |j| segs[j] = .{ .line = .{ q[j], q[(j + 1) % 3] } };
                const sub = try al.dupe(figure_.Subpath, &.{.{ .segments = segs, .closed = true }});
                return .{ .subpaths = sub, .fill = stroke.color, .pen = true };
            },
            .dot => {
                var buf: [4]geom.Segment = undefined;
                const segs = try al.dupe(geom.Segment, geom.arc(p, size / 3, 0, 2 * std.math.pi, &buf));
                const sub = try al.dupe(figure_.Subpath, &.{.{ .segments = segs, .closed = true }});
                return .{ .subpaths = sub, .fill = stroke.color, .pen = true };
            },
            .bar => {
                const h = size / 2;
                const segs = try al.dupe(geom.Segment, &.{.{ .line = .{ .{ .x = p.x + n.x * h, .y = p.y + n.y * h }, .{ .x = p.x - n.x * h, .y = p.y - n.y * h } } }});
                const sub = try al.dupe(figure_.Subpath, &.{.{ .segments = segs, .closed = false }});
                var st = stroke;
                st.dash = &.{};
                return .{ .subpaths = sub, .stroke = st };
            },
        }
    }

    pub fn connectorStyleIndex(m: *const Model, id: ObjectId) ?usize {
        for (m.connector_styles.items, 0..) |st, i| if (st.id == id) return i;
        return null;
    }

    /// Connector style `id`, or the default (a plain arrow at the start)
    /// when there is none of that ID.
    pub fn connectorStyleOf(m: *const Model, id: ObjectId) ConnectorStyle {
        if (m.connectorStyleIndex(id)) |i| return m.connector_styles.items[i];
        return .{};
    }

    /// The connector style leaders take: the one named "Leader", made
    /// (a solid pen, an arrow at the start) when there is none.
    fn leaderStyle(m: *Model) Error!ObjectId {
        for (m.connector_styles.items) |st| if (std.mem.eql(u8, m.nameOf(st), "Leader")) return st.id;
        // A solid pen: the first undashed stroke style, else one made.
        var stroke: ObjectId = .none;
        for (m.stroke_styles.items) |st| if (st.stroke.dash.len == 0) {
            stroke = st.id;
            break;
        };
        if (stroke == .none) stroke = try m.addStrokeStyle("Leader", .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .width = 0.25, .cap = .round, .join = .round });
        const id = m.newId();
        try m.connector_styles.append(m.a(), .{ .id = id, .stroke = stroke });
        try m.nameItem(&m.connector_styles.items[m.connector_styles.items.len - 1], "Leader");
        return id;
    }

    /// Changes connector style `style.id`: the connections in it follow.
    pub fn setConnectorStyle(m: *Model, style: ConnectorStyle) Error!void {
        const i = m.connectorStyleIndex(style.id) orelse return error.NoSuchStyle;
        if (!(style.size > 0) or !std.math.isFinite(style.size)) return error.BadValue;
        if (!(style.radius > 0) or !(style.lead >= 0) or !std.math.isFinite(style.radius) or !std.math.isFinite(style.lead)) return error.BadValue;
        if (style.stroke != .none and m.strokeStyleIndex(style.stroke) == null) return error.NoSuchStyle;
        var st = style;
        st.id = m.connector_styles.items[i].id;
        m.connector_styles.items[i] = st;
        try m.syncSketchFigures(.none);
        m.revision += 1;
    }

    /// Gives connection `ci` of `sk` connector style `id`, and the style's
    /// bend radius and leads to start from.
    fn styleConnector(m: *Model, sk: *sketch_.Sketch, ci: usize, id: ObjectId) void {
        const cs = m.connectorStyleOf(id);
        const c = &sk.connectors.items[ci];
        c.style = @intFromEnum(id);
        c.radius = cs.radius;
        c.lead = cs.lead;
    }

    /// Adds a connection to sketch `sketch` from `from` (a point, a side or
    /// curve, or nowhere), of kind `kind`, in the leaders' style; with
    /// `to`, made to reach that point (a Dubins path). Returns its index.
    pub fn addConnection(m: *Model, sketch: ObjectId, from: sketch_.connector.From, to: ?sketch_.PointRef, kind: sketch_.connector.Kind) Error!u32 {
        const ski = m.sketchIndex(sketch) orelse return error.NoSuchItem;
        const style = try m.leaderStyle();
        const sk = &m.sketches.items[ski].sketch;
        const ci = sketch_.connector.add(sk, m.a(), from, .segments, 3, 6, false) catch |e| return switch (e) {
            error.NotOnACurve => error.NotOnACurve,
            error.OutOfMemory => error.OutOfMemory,
            else => error.NoSuchItem,
        };
        m.styleConnector(sk, ci, style);
        if (to) |p| {
            sketch_.connector.reach(sk, m.a(), ci, p) catch |e| return switch (e) {
                error.OutOfMemory => error.OutOfMemory,
                else => error.NoSuchItem,
            };
        } else if (kind == .dubins) sketch_.connector.convert(sk, m.a(), ci, .dubins) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.NoSuchItem,
        };
        _ = try sk.solve(m.arena.child_allocator);
        m.sketches.items[ski].version +%= 1;
        _ = try m.sketchFigureFor(ski, true);
        try m.syncSketchFigures(sketch);
        m.revision += 1;
        return @intCast(ci);
    }

    /// Sets connection `ci`'s own bend radius and leads (a Dubins path's).
    pub fn setConnectorShape(m: *Model, sketch: ObjectId, ci: u32, radius: f64, lead: f64) Error!void {
        const ski = m.sketchIndex(sketch) orelse return error.NoSuchItem;
        const sk = &m.sketches.items[ski].sketch;
        if (ci >= sk.connectors.items.len) return error.NoSuchItem;
        sketch_.connector.setShape(sk, m.a(), ci, radius, lead) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.BadValue,
        };
        _ = try sk.solve(m.arena.child_allocator);
        m.sketches.items[ski].version +%= 1;
        try m.syncSketchFigures(sketch);
        m.revision += 1;
    }

    /// Holds connection `ci` of sketch `sketch`'s end level, or frees its
    /// direction (a caption's leader stays level).
    pub fn setConnectorLevel(m: *Model, sketch: ObjectId, ci: u32, level: bool) Error!void {
        const ski = m.sketchIndex(sketch) orelse return error.NoSuchItem;
        const sk = &m.sketches.items[ski].sketch;
        if (ci >= sk.connectors.items.len) return error.NoSuchItem;
        if (!level) for (m.sketches.items[ski].captions.items) |sc| if (sc.connector == ci) return error.BadValue;
        sketch_.connector.setLevel(sk, m.a(), ci, level) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.BadValue,
        };
        _ = try sk.solve(m.arena.child_allocator);
        m.sketches.items[ski].version +%= 1;
        try m.syncSketchFigures(sketch);
        m.revision += 1;
    }

    /// Makes connection `ci` of sketch `sketch` a path of kind `kind`
    /// (joined segments, or a Dubins path); its ends stay where they are.
    pub fn setConnectorKind(m: *Model, sketch: ObjectId, ci: u32, kind: sketch_.connector.Kind) Error!void {
        const ski = m.sketchIndex(sketch) orelse return error.NoSuchItem;
        const sk = &m.sketches.items[ski].sketch;
        if (ci >= sk.connectors.items.len) return error.NoSuchItem;
        sketch_.connector.convert(sk, m.a(), ci, kind) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.BadValue,
        };
        _ = try sk.solve(m.arena.child_allocator);
        m.sketches.items[ski].version +%= 1;
        try m.syncSketchFigures(sketch);
        m.revision += 1;
    }

    /// The area fill `fill` covers in sketch `sk`, in `pattern`: exact
    /// contours (a hatch's lines as thin areas cut to it).
    /// The segments of fill `fill`'s boundary: its whole curves and its
    /// pieces.
    fn fillBoundary(al: std.mem.Allocator, sk: *const sketch_.Sketch, fill: figure_.Fill) Error![]geom.Segment {
        var segs: std.ArrayList(geom.Segment) = .empty;
        if (fill.cell) |c| {
            if (c.geom >= sk.geometry.items.len or sk.geometry.items[c.geom].removed) return segs.items;
            const t = switch (sk.geometry.items[c.geom].kind) {
                .tessellation => |x| x,
                else => return segs.items,
            };
            const o = (try sketch_.tessellation.cell(sk, al, t, c.i, c.j, c.k)) orelse return segs.items;
            for (o.wires) |ct| try segs.appendSlice(al, ct.segments);
            return segs.items;
        }
        try segs.appendSlice(al, try sk.segmentsOf(al, fill.geoms));
        for (fill.pieces) |pc| try sketch_.pieces.appendSegments(sk, al, pc, &segs);
        return segs.items;
    }

    fn fillRegion(al: std.mem.Allocator, sk: *const sketch_.Sketch, fill: figure_.Fill, pattern: figure_.Pattern) Error!geom.Region {
        const Sk = sketch_.Sketch;
        const edge = try Sk.chain(al, try fillBoundary(al, sk, fill));
        if (edge.wires.len == 0) return .blank;
        var inputs: std.ArrayList(geom.Region) = .empty;
        try inputs.append(al, .{ .wires = edge.wires });
        const box = (geom.Region{ .wires = edge.wires }).bounds();
        // The holes: the closed paths of the rest of the sketch's bounded
        // geometry inside it (each circle a path of its own).
        if (!fill.enclosed) {
            var rest: std.ArrayList(geom.Segment) = .empty;
            var circles: std.ArrayList(geom.Wire) = .empty;
            for (sk.geometry.items, 0..) |g, gi| {
                if (g.removed or g.reference) continue;
                if (std.mem.indexOfScalar(u32, fill.geoms, @intCast(gi)) != null) continue;
                if (for (fill.pieces) |pc| {
                    if (pc.geom == gi) break true;
                } else false) continue;
                if (g.kind == .circle) {
                    var one: std.ArrayList(geom.Segment) = .empty;
                    try sk.appendSegments(al, g, &one);
                    try circles.append(al, .{ .segments = one.items });
                } else try sk.appendSegments(al, g, &rest);
            }
            const chained = try Sk.chain(al, rest.items);
            try circles.appendSlice(al, chained.wires);
            for (circles.items) |c| {
                if (c.segments.len == 0) continue;
                if (!insideContours(edge.wires, c.segments[0].at(0.5))) continue;
                try inputs.append(al, .{ .wires = try al.dupe(geom.Wire, &.{c}) });
            }
        }
        const holes = inputs.items.len - 1;
        switch (pattern) {
            .solid, .image => {},
            .hatch => |h| {
                if (!(h.spacing > 0) or !(h.width > 0)) return .blank;
                // Strips across the box, at the angle, a spacing apart.
                const th = h.angle * std.math.pi / 180;
                const d: geom.Point = .{ .x = @cos(th), .y = @sin(th) };
                const n: geom.Point = .{ .x = -d.y, .y = d.x };
                const c: geom.Point = .{ .x = (box.x0 + box.x1) / 2, .y = (box.y0 + box.y1) / 2 };
                const half = std.math.hypot(box.x1 - box.x0, box.y1 - box.y0) / 2 + h.width;
                const count: usize = @intFromFloat(@min(4000, @ceil(half / h.spacing)));
                var strips: std.ArrayList(geom.Wire) = .empty;
                var k: isize = -@as(isize, @intCast(count));
                while (k <= @as(isize, @intCast(count))) : (k += 1) {
                    const o = @as(f64, @floatFromInt(k)) * h.spacing;
                    const lo = o - h.width / 2;
                    const hi = o + h.width / 2;
                    const P = struct {
                        fn p(cc: geom.Point, dd: geom.Point, nn: geom.Point, t: f64, s: f64) geom.Point {
                            return .{ .x = cc.x + dd.x * t + nn.x * s, .y = cc.y + dd.y * t + nn.y * s };
                        }
                    };
                    const q = [4]geom.Point{ P.p(c, d, n, -half, lo), P.p(c, d, n, half, lo), P.p(c, d, n, half, hi), P.p(c, d, n, -half, hi) };
                    const segs = try al.alloc(geom.Segment, 4);
                    for (0..4) |j| segs[j] = .{ .line = .{ q[j], q[(j + 1) % 4] } };
                    try strips.append(al, .{ .segments = segs });
                }
                try inputs.append(al, .{ .wires = strips.items });
            },
        }
        const R = struct {
            holes: usize,
            fn inside(ctx: *const anyopaque, in: []const bool) bool {
                const r: *const @This() = @ptrCast(@alignCast(ctx));
                if (!in[0]) return false;
                for (in[1 .. 1 + r.holes]) |x| if (x) return false;
                return in.len == 1 + r.holes or in[in.len - 1];
            }
        };
        const r: R = .{ .holes = holes };
        return geom.boolean.combine(al, inputs.items, .{ .ctx = &r, .inside = R.inside }) catch return error.OutOfMemory;
    }

    /// Whether `p` is inside `contours` (even-odd), their segments
    /// flattened finely.
    fn insideContours(contours: []const geom.Wire, p: geom.Point) bool {
        var in = false;
        for (contours) |c| for (c.segments) |sg| {
            var prev = sg.start();
            for (1..33) |i| {
                const q = sg.at(@as(f64, @floatFromInt(i)) / 32);
                if ((prev.y > p.y) != (q.y > p.y)) {
                    const x = prev.x + (p.y - prev.y) * (q.x - prev.x) / (q.y - prev.y);
                    if (x > p.x) in = !in;
                }
                prev = q;
            }
        };
        return in;
    }

    pub fn fillStyleIndex(m: *const Model, id: ObjectId) ?usize {
        for (m.fill_styles.items, 0..) |st, i| if (st.id == id) return i;
        return null;
    }

    fn checkFill(st: FillStyle) Error!void {
        switch (st.pattern) {
            .solid => {},
            .hatch => |h| if (!(h.spacing > 0) or !(h.width > 0) or !std.math.isFinite(h.angle) or !(h.width < h.spacing) or !std.math.isFinite(h.spacing)) return error.BadValue,
            .image => |im| if (!(im.bleed >= 0) or !(im.scale > 0) or !std.math.isFinite(im.turn) or !std.math.isFinite(im.offset.x) or !std.math.isFinite(im.offset.y)) return error.BadValue,
        }
    }

    /// Adds a fill style; returns its ID.
    pub fn addFillStyle(m: *Model, name: []const u8, style: FillStyle) Error!ObjectId {
        try checkFill(style);
        var st = style;
        st.id = m.newId();
        try m.fill_styles.append(m.a(), st);
        try m.nameItem(&m.fill_styles.items[m.fill_styles.items.len - 1], name);
        m.revision += 1;
        return st.id;
    }

    /// Changes fill style `id` (its name too): the fills in it follow.
    pub fn setFillStyle(m: *Model, id: ObjectId, style: FillStyle) Error!void {
        const i = m.fillStyleIndex(id) orelse return error.NoSuchStyle;
        try checkFill(style);
        var st = style;
        st.id = id;
        st.slot = try m.a().dupe(u8, style.slot);
        // A colour given as a value lets go of the named colour.
        if (!std.meta.eql(m.fill_styles.items[i].color, style.color)) st.colour = .none;
        m.fill_styles.items[i] = st;
        try m.syncSketchFigures(.none);
        m.revision += 1;
    }

    /// The finish fill style `name` gives (empty: none, or no such style).
    pub fn fillFinish(m: *const Model, name: []const u8) []const u8 {
        for (m.fill_styles.items) |st| if (std.mem.eql(u8, m.nameOf(st), name)) return st.finish;
        return "";
    }

    /// Makes fill style `id` the one new fills take.
    pub fn setCurrentFill(m: *Model, id: ObjectId) Error!void {
        if (m.fillStyleIndex(id) == null) return error.NoSuchStyle;
        m.current_fill = id;
        m.revision += 1;
    }

    /// The fill style new fills take: the current one, else the first.
    pub fn currentFill(m: *const Model) ?ObjectId {
        if (m.fillStyleIndex(m.current_fill) != null) return m.current_fill;
        return if (m.fill_styles.items.len > 0) m.fill_styles.items[0].id else null;
    }

    /// The fill style new fills take, made (a 45° hatch, meaning a
    /// cutout) when the document has none.
    fn fillStyleForNew(m: *Model) Error!ObjectId {
        if (m.currentFill()) |id| return id;
        const id = try m.addFillStyle("Hatch 45°", .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .pattern = .{ .hatch = .{} }, .cutout = true });
        m.current_fill = id;
        return id;
    }

    /// `setInk` as a draft (the sketch editor's): the change shows in the
    /// editor, and reaches the drawing's uses only when the sketch is
    /// accepted (`acceptSketch`); discarded with its draft.
    pub fn setInkDraft(m: *Model, index: usize, g: u32, on: bool) Error!void {
        const fi = try m.beginMarksDraft(index);
        const kept = m.swapMarks(fi);
        errdefer _ = m.swapMarks(fi);
        try m.setInk(index, g, on);
        m.endMarksDraft(fi, kept);
        try m.syncSketchFigures(m.sketches.items[index].id);
    }

    /// `setFill` as a draft (see `setInkDraft`).
    pub fn setFillDraft(m: *Model, index: usize, geoms: []const u32, enclosed: bool, on: bool) Error!void {
        const fi = try m.beginMarksDraft(index);
        const kept = m.swapMarks(fi);
        errdefer _ = m.swapMarks(fi);
        try m.setFill(index, geoms, enclosed, on);
        m.endMarksDraft(fi, kept);
        try m.syncSketchFigures(m.sketches.items[index].id);
    }

    /// Opens sketch `index`'s draft for its drawing's marks: the sketch
    /// kept as accepted (as `editSketchDraft` does), the drawing made if
    /// it has none, its pending marks started from its own. The figure's
    /// index.
    fn beginMarksDraft(m: *Model, index: usize) Error!usize {
        const it = try m.sketchAt(index);
        if (it.accepted == null) it.accepted = try it.sketch.clone(m.a());
        const fi = (try m.sketchFigureFor(index, true)).?;
        const f = &m.figures.items[fi];
        if (f.pending == null) f.pending = .{ .inks = f.inks, .fills = f.fills };
        return fi;
    }

    /// Puts figure `fi`'s pending marks in its own place, for the plain
    /// edit to work on; returns the marks it had (to put back).
    fn swapMarks(m: *Model, fi: usize) figure_.Marks {
        const f = &m.figures.items[fi];
        const own: figure_.Marks = .{ .inks = f.inks, .fills = f.fills };
        const p = f.pending orelse return own;
        f.inks = p.inks;
        f.fills = p.fills;
        f.pending = own;
        return own;
    }

    /// After the plain edit: its result pending, the figure's own marks back.
    fn endMarksDraft(m: *Model, fi: usize, kept: figure_.Marks) void {
        const f = &m.figures.items[fi];
        f.pending = .{ .inks = f.inks, .fills = f.fills };
        f.inks = kept.inks;
        f.fills = kept.fills;
    }

    /// Fills the area geometry `geoms` of sketch `index` closes, in the
    /// current fill style, its enclosed paths filled too or left out
    /// (`enclosed`); with `on` false, takes off the fill of that boundary.
    /// A fill of the same boundary is replaced.
    pub fn setFill(m: *Model, index: usize, geoms: []const u32, enclosed: bool, on: bool) Error!void {
        return m.setFillPieces(index, geoms, &.{}, enclosed, on);
    }

    /// `setFill` of a boundary of whole curves `geoms` and pieces `ps`.
    fn setFillPieces(m: *Model, index: usize, geoms: []const u32, ps: []const figure_.Piece, enclosed: bool, on: bool) Error!void {
        const item = try m.sketchAt(index);
        if (geoms.len + ps.len == 0) return error.NoSuchItem;
        for (geoms) |g| if (g >= item.sketch.geometry.items.len or item.sketch.geometry.items[g].removed) return error.NoSuchItem;
        for (ps) |p| if (p.geom >= item.sketch.geometry.items.len or item.sketch.geometry.items[p.geom].removed) return error.NoSuchItem;
        const sorted = try m.a().dupe(u32, geoms);
        std.mem.sort(u32, sorted, {}, std.sort.asc(u32));
        const own_ps = try m.a().dupe(figure_.Piece, ps);
        // The boundary must close.
        {
            var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
            defer scratch.deinit();
            const ch = try sketch_.Sketch.chain(scratch.allocator(), try fillBoundary(scratch.allocator(), &item.sketch, .{ .geoms = sorted, .pieces = own_ps, .style = .none }));
            if (on and (ch.wires.len == 0 or ch.open > 0)) return error.NotEnclosed;
        }
        const fi = try m.sketchFigureFor(index, on) orelse return;
        const f = &m.figures.items[fi];
        var fills: std.ArrayList(figure_.Fill) = .empty;
        var replaced = false;
        for (f.fills) |k| {
            if (!sameBoundary(k, sorted, own_ps)) {
                try fills.append(m.a(), k);
            } else if (on) {
                // In its place, the current style taken.
                try fills.append(m.a(), .{ .geoms = sorted, .pieces = own_ps, .style = try m.fillStyleForNew(), .enclosed = enclosed });
                replaced = true;
            }
        }
        if (on and !replaced) try fills.append(m.a(), .{ .geoms = sorted, .pieces = own_ps, .style = try m.fillStyleForNew(), .enclosed = enclosed });
        f.fills = fills.items;
        try m.syncSketchFigures(item.id);
        m.revision += 1;
    }

    /// The figure over sketch `index`, made when it has none and `make`.
    fn sketchFigureFor(m: *Model, index: usize, make: bool) Error!?usize {
        const item = try m.sketchAt(index);
        if (m.sketchFigure(item.id)) |fi| return fi;
        if (!make) return null;
        var name_buf: [64]u8 = undefined;
        const base = std.fmt.bufPrint(&name_buf, "{s} figure", .{m.nameOf(item)}) catch "Figure";
        var buf2: [80]u8 = undefined;
        const name = m.freshName(&buf2, .figures, base);
        try m.figures.append(m.a(), .{ .id = m.newId(), .paths = &.{}, .sketch = item.id });
        try m.nameItem(&m.figures.items[m.figures.items.len - 1], try m.a().dupe(u8, name));
        return m.figures.items.len - 1;
    }

    /// The stroke style new ink takes, made (a fine black pen) when the
    /// document has none.
    fn inkStyle(m: *Model) Error!ObjectId {
        if (m.currentStroke()) |id| return id;
        const id = try m.addStrokeStyle("Pen", .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .width = 0.3, .cap = .round, .join = .round });
        m.current_stroke = id;
        return id;
    }

    /// Inks geometry `g` of sketch `index` in the current stroke style
    /// (`on`), or takes its ink off. The sketch's figure is made when it
    /// has none.
    pub fn setInk(m: *Model, index: usize, g: u32, on: bool) Error!void {
        return m.setInkPiece(index, .{ .geom = g }, on);
    }

    /// Inks piece `p` of sketch `index`'s geometry (see `setInk`).
    fn setInkPiece(m: *Model, index: usize, p: figure_.Piece, on: bool) Error!void {
        const item = try m.sketchAt(index);
        if (p.geom >= item.sketch.geometry.items.len or item.sketch.geometry.items[p.geom].removed) return error.NoSuchItem;
        const fi = try m.sketchFigureFor(index, on) orelse return;
        const f = &m.figures.items[fi];
        var inks: std.ArrayList(figure_.Ink) = .empty;
        for (f.inks) |k| if (!k.piece().eql(p)) try inks.append(m.a(), k);
        if (on) try inks.append(m.a(), .{ .geom = p.geom, .part = p.part, .from = p.from, .to = p.to, .style = try m.inkStyle() });
        f.inks = inks.items;
        try m.syncSketchFigures(item.id);
        m.revision += 1;
    }

    /// Inks the chosen pieces `found` of sketch `index` (whole curves or
    /// pieces between their cuts) in the current stroke style, or takes
    /// their ink off: a draft, as `setInkDraft`. Inking makes each piece
    /// lasting first (`sketch.pieces.attach`): points where curves cross
    /// it, held on both by constraints, in the sketch's draft.
    pub fn inkPiecesDraft(m: *Model, index: usize, found: []const sketch_.pieces.Found, on: bool) Error!void {
        const fi = try m.beginMarksDraft(index);
        const it = m.sketches.items[index];
        var made = false;
        var ps: std.ArrayList(figure_.Piece) = .empty;
        for (found) |f| {
            const n = it.sketch.constraints.items.len;
            const p = (try sketch_.pieces.attach(&it.sketch, m.a(), f, on)) orelse continue;
            made = made or it.sketch.constraints.items.len != n;
            try ps.append(m.a(), p);
        }
        if (made) {
            it.version +%= 1;
            _ = try it.sketch.solve(m.arena.child_allocator);
        }
        const kept = m.swapMarks(fi);
        errdefer _ = m.swapMarks(fi);
        for (ps.items) |p| try m.setInkPiece(index, p, on);
        m.endMarksDraft(fi, kept);
        try m.syncSketchFigures(it.id);
        for (m.panels.items, 0..) |pn, pi| if (pn.sketch == it.id) try m.syncSketchPanel(pi);
        m.revision += 1;
    }

    /// Whether the chosen piece `f` of sketch `index` is inked in the
    /// current stroke style in its drawing (as the editor shows it).
    pub fn pieceInked(m: *Model, index: usize, f: sketch_.pieces.Found) bool {
        const it = m.sketchAt(index) catch return false;
        const fi = m.sketchFigure(it.id) orelse return false;
        const cur = m.currentStroke() orelse return false;
        const p = (sketch_.pieces.attach(&it.sketch, m.a(), f, false) catch return false) orelse return false;
        const fig = m.figures.items[fi];
        const inks = if (fig.pending) |pd| pd.inks else fig.inks;
        for (inks) |k| if (k.style == cur and k.piece().eql(p)) return true;
        return false;
    }

    /// Fills the area the chosen pieces `found` of sketch `index` close
    /// (whole curves, or pieces between their cuts), as `setFillDraft`;
    /// the pieces made lasting first, as `inkPiecesDraft` does.
    pub fn fillPiecesDraft(m: *Model, index: usize, found: []const sketch_.pieces.Found, enclosed: bool, on: bool) Error!void {
        const fi = try m.beginMarksDraft(index);
        const it = m.sketches.items[index];
        var made = false;
        var geoms: std.ArrayList(u32) = .empty;
        var ps: std.ArrayList(figure_.Piece) = .empty;
        for (found) |f| {
            const n = it.sketch.constraints.items.len;
            const p = (try sketch_.pieces.attach(&it.sketch, m.a(), f, on)) orelse return if (on) error.NoSuchItem else {};
            made = made or it.sketch.constraints.items.len != n;
            if (p.whole() and p.part.isWhole()) try geoms.append(m.a(), p.geom) else try ps.append(m.a(), p);
        }
        if (made) {
            it.version +%= 1;
            _ = try it.sketch.solve(m.arena.child_allocator);
        }
        const kept = m.swapMarks(fi);
        errdefer _ = m.swapMarks(fi);
        try m.setFillPieces(index, geoms.items, ps.items, enclosed, on);
        m.endMarksDraft(fi, kept);
        try m.syncSketchFigures(it.id);
        m.revision += 1;
    }

    /// Fill `k` of sketch `index`'s drawing (as the editor shows it) with
    /// the pieces of `found` added to its boundary, or taken out where it
    /// has them already (even-odd: a face beside it joined, a path inside
    /// it a hole); taken off when nothing is left.
    pub fn fillXorDraft(m: *Model, index: usize, k: usize, found: []const sketch_.pieces.Found) Error!void {
        const fi = try m.beginMarksDraft(index);
        const it = m.sketches.items[index];
        var made = false;
        var add: std.ArrayList(figure_.Piece) = .empty;
        for (found) |f| {
            const n = it.sketch.constraints.items.len;
            const p = (try sketch_.pieces.attach(&it.sketch, m.a(), f, true)) orelse return error.NoSuchItem;
            made = made or it.sketch.constraints.items.len != n;
            try add.append(m.a(), p);
        }
        if (made) {
            it.version +%= 1;
            _ = try it.sketch.solve(m.arena.child_allocator);
        }
        const kept = m.swapMarks(fi);
        errdefer _ = m.swapMarks(fi);
        const f = &m.figures.items[fi];
        if (k >= f.fills.len) return error.NoSuchItem;
        const old = f.fills[k];
        var all: std.ArrayList(figure_.Piece) = .empty;
        for (old.geoms) |g| try all.append(m.a(), .{ .geom = g });
        try all.appendSlice(m.a(), old.pieces);
        try xorPieces(m.a(), &all, add.items);
        var geoms: std.ArrayList(u32) = .empty;
        var ps: std.ArrayList(figure_.Piece) = .empty;
        for (all.items) |p| if (p.whole() and p.part.isWhole()) try geoms.append(m.a(), p.geom) else try ps.append(m.a(), p);
        std.mem.sort(u32, geoms.items, {}, std.sort.asc(u32));
        var fills: std.ArrayList(figure_.Fill) = .empty;
        try fills.appendSlice(m.a(), f.fills);
        if (all.items.len == 0) {
            _ = fills.orderedRemove(k);
        } else {
            var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
            defer scratch.deinit();
            const next: figure_.Fill = .{ .geoms = geoms.items, .pieces = ps.items, .style = old.style, .enclosed = old.enclosed };
            const ch = try sketch_.Sketch.chain(scratch.allocator(), try fillBoundary(scratch.allocator(), &it.sketch, next));
            if (ch.wires.len == 0 or ch.open > 0) return error.NotEnclosed;
            fills.items[k] = next;
        }
        f.fills = fills.items;
        try m.syncSketchFigures(it.id);
        m.endMarksDraft(fi, kept);
        try m.syncSketchFigures(it.id);
        m.revision += 1;
    }

    /// The fill of sketch `index`'s drawing (as the editor shows it) whose
    /// boundary is exactly the chosen pieces `found`, if one is: its index.
    pub fn piecesFill(m: *Model, index: usize, found: []const sketch_.pieces.Found) ?usize {
        const it = m.sketchAt(index) catch return null;
        const fi = m.sketchFigure(it.id) orelse return null;
        var geoms: std.ArrayList(u32) = .empty;
        var ps: std.ArrayList(figure_.Piece) = .empty;
        for (found) |f| {
            const p = (sketch_.pieces.attach(&it.sketch, m.a(), f, false) catch return null) orelse return null;
            if (p.whole() and p.part.isWhole()) geoms.append(m.a(), p.geom) catch return null else ps.append(m.a(), p) catch return null;
        }
        const fig = m.figures.items[fi];
        const fills = if (fig.pending) |pd| pd.fills else fig.fills;
        for (fills, 0..) |fl, i| if (sameBoundary(fl, geoms.items, ps.items)) return i;
        return null;
    }

    /// Whether fill `fl`'s boundary is whole curves `geoms` and pieces
    /// `ps` (any order).
    /// Fills cell (i, j, k) of tessellation geometry `g` of sketch `index`
    /// in the current fill style (one there already takes it), or takes
    /// its fill off (`on` false): as a draft while the sketch is being
    /// edited (`draft`), else at once.
    pub fn setCellFill(m: *Model, index: usize, cell: figure_.Fill.Cell, on: bool, draft: bool) Error!void {
        const item = try m.sketchAt(index);
        if (cell.geom >= item.sketch.geometry.items.len or item.sketch.geometry.items[cell.geom].kind != .tessellation) return error.NoSuchItem;
        const fi = if (draft) try m.beginMarksDraft(index) else (try m.sketchFigureFor(index, true)).?;
        const kept = if (draft) m.swapMarks(fi) else undefined;
        const f = &m.figures.items[fi];
        var fills: std.ArrayList(figure_.Fill) = .empty;
        for (f.fills) |k| {
            if (k.cell) |c| if (std.meta.eql(c, cell)) continue;
            try fills.append(m.a(), k);
        }
        if (on) try fills.append(m.a(), .{ .geoms = &.{}, .cell = cell, .style = try m.fillStyleForNew(), .enclosed = true });
        f.fills = fills.items;
        if (draft) m.endMarksDraft(fi, kept);
        try m.syncSketchFigures(item.id);
        if (!draft) for (m.panels.items, 0..) |pn, pi| if (pn.sketch == item.id) try m.syncSketchPanel(pi);
        m.revision += 1;
    }

    fn sameBoundary(fl: figure_.Fill, geoms: []const u32, ps: []const figure_.Piece) bool {
        if (fl.cell != null) return false;
        if (fl.geoms.len != geoms.len or fl.pieces.len != ps.len) return false;
        for (geoms) |g| if (std.mem.indexOfScalar(u32, fl.geoms, g) == null) return false;
        for (ps) |p| {
            if (for (fl.pieces) |q| {
                if (q.eql(p)) break false;
            } else true) return false;
        }
        return true;
    }

    pub fn strokeStyleIndex(m: *const Model, id: ObjectId) ?usize {
        for (m.stroke_styles.items, 0..) |st, i| if (st.id == id) return i;
        return null;
    }

    fn checkStroke(st: figure_.Stroke) Error!void {
        if (!(st.width > 0) or !std.math.isFinite(st.width) or !(st.miter_limit >= 1)) return error.BadValue;
        for (st.dash) |d| if (!(d >= 0) or !std.math.isFinite(d)) return error.BadValue;
        if (!std.math.isFinite(st.dash_offset)) return error.BadValue;
    }

    /// A stroke with its dash pattern in the model's memory.
    fn ownStroke(m: *Model, st: figure_.Stroke) Error!figure_.Stroke {
        var o = st;
        o.dash = try m.a().dupe(f64, st.dash);
        return o;
    }

    /// Adds a stroke style; returns its ID.
    pub fn addStrokeStyle(m: *Model, name: []const u8, stroke: figure_.Stroke) Error!ObjectId {
        try checkStroke(stroke);
        const id = m.newId();
        try m.stroke_styles.append(m.a(), .{ .id = id, .stroke = try m.ownStroke(stroke) });
        try m.nameItem(&m.stroke_styles.items[m.stroke_styles.items.len - 1], try m.a().dupe(u8, name));
        m.revision += 1;
        return id;
    }

    /// Changes stroke style `id` (its name too): the ink in it follows.
    pub fn setStrokeStyle(m: *Model, id: ObjectId, name: []const u8, stroke: figure_.Stroke) Error!void {
        const i = m.strokeStyleIndex(id) orelse return error.NoSuchStyle;
        try checkStroke(stroke);
        const was = m.stroke_styles.items[i];
        // A colour typed as a value lets go of the named colour.
        const keep = if (std.meta.eql(was.stroke.color, stroke.color)) was.colour else .none;
        m.stroke_styles.items[i] = .{ .id = id, .stroke = try m.ownStroke(stroke), .colour = keep };
        try m.setName(was.id, name);
        try m.syncSketchFigures(.none);
        m.revision += 1;
    }

    /// Makes stroke style `id` the one new ink takes.
    pub fn setCurrentStroke(m: *Model, id: ObjectId) Error!void {
        if (m.strokeStyleIndex(id) == null) return error.NoSuchStyle;
        m.current_stroke = id;
        m.revision += 1;
    }

    /// The stroke style new ink takes: the current one, else the first;
    /// null when there is none.
    pub fn currentStroke(m: *const Model) ?ObjectId {
        if (m.strokeStyleIndex(m.current_stroke) != null) return m.current_stroke;
        return if (m.stroke_styles.items.len > 0) m.stroke_styles.items[0].id else null;
    }

    // ---- Named colours (blueprint "Named colours for ink and fills") ----

    pub fn colourIndex(m: *const Model, id: ObjectId) ?usize {
        for (m.colours.items, 0..) |c, i| if (c.id == id) return i;
        return null;
    }

    /// The document colour named `name` (names matched loosely), or null.
    pub fn colourNamedHere(m: *const Model, name: []const u8) ?ObjectId {
        for (m.colours.items) |c| if (colour_.sameName(m.nameOf(c), name)) return c.id;
        return null;
    }

    /// Adds a colour of its own value (`text`, CSS Color 4 notation),
    /// named `name`; returns its ID. A name already taken is refused.
    pub fn addColour(m: *Model, name: []const u8, text: []const u8) Error!ObjectId {
        const v = colour_.parse(text) orelse return error.BadValue;
        if (std.mem.trim(u8, name, " ").len == 0 or m.colourNamedHere(name) != null) return error.BadValue;
        const id = m.newId();
        try m.colours.append(m.a(), .{ .id = id, .value = v });
        try m.nameItem(&m.colours.items[m.colours.items.len - 1], try m.a().dupe(u8, std.mem.trim(u8, name, " ")));
        m.revision += 1;
        return id;
    }

    /// The colour named `name`: the document's own, else a catalogue's
    /// row of that name (the document's colour sheets first, then the
    /// built-in catalogues, copied in when used), added to the document
    /// linked to its row. Names are matched loosely ("Steel Blue" finds
    /// `steelblue`); the colour takes the row's spelling. Returns its ID.
    pub fn colourByName(m: *Model, name: []const u8) Error!ObjectId {
        if (m.colourNamedHere(name)) |id| return id;
        const found = m.catalogueRow(name) orelse found: {
            for (datasheets_.builtins) |b| {
                if (!b.colours) continue;
                var p = datasheets_.parse(m.arena.child_allocator, b.csv) catch continue;
                defer p.deinit(m.arena.child_allocator);
                if (datasheets_.colourNamed(p, name) == null) continue;
                _ = try m.addBuiltinSheet(b.id);
                break :found m.catalogueRow(name) orelse return error.NoSuchObject;
            }
            return error.NoSuchObject;
        };
        const id = m.newId();
        try m.colours.append(m.a(), .{ .id = id, .value = found.value, .sheet = found.sheet, .row = try m.a().dupe(u8, found.row) });
        try m.nameItem(&m.colours.items[m.colours.items.len - 1], try m.a().dupe(u8, found.row));
        m.revision += 1;
        return id;
    }

    const CatalogueRow = struct { sheet: ObjectId, row: []const u8, value: colour_.Value };

    /// The row named `name` in a colour sheet of the document (a data
    /// sheet with a colour column), the first found.
    fn catalogueRow(m: *const Model, name: []const u8) ?CatalogueRow {
        for (m.sheets.items) |sh| {
            if (!sh.data) continue;
            const col = for (0..sh.columnCount()) |ci| {
                if (sh.measure(ci).kind == .colour) break ci;
            } else continue;
            for (0..sh.dataRows().len) |ri| {
                if (!colour_.sameName(sh.key(ri), name)) continue;
                const v = colour_.parse(sh.dataCell(ri, col)) orelse continue;
                return .{ .sheet = sh.id, .row = sh.key(ri), .value = v };
            }
        }
        return null;
    }

    /// Changes colour `id`'s own value; a linked colour is refused (detach
    /// it first). Pens and fill styles taking it follow.
    pub fn setColourValue(m: *Model, id: ObjectId, text: []const u8) Error!void {
        const i = m.colourIndex(id) orelse return error.NoSuchObject;
        if (m.colours.items[i].linked()) return error.Sealed;
        m.colours.items[i].value = colour_.parse(text) orelse return error.BadValue;
        try m.syncColours();
        m.revision += 1;
    }

    /// Lets colour `id` go of its catalogue row: its value stays, now its
    /// own.
    pub fn detachColour(m: *Model, id: ObjectId) Error!void {
        const i = m.colourIndex(id) orelse return error.NoSuchObject;
        m.colours.items[i].sheet = .none;
        m.colours.items[i].row = "";
        m.revision += 1;
    }

    /// Makes stroke style `style` take colour `colour` (`.none`: keep its
    /// value as its own).
    pub fn setStrokeColour(m: *Model, style: ObjectId, colour: ObjectId) Error!void {
        const i = m.strokeStyleIndex(style) orelse return error.NoSuchStyle;
        if (colour != .none and m.colourIndex(colour) == null) return error.NoSuchObject;
        m.stroke_styles.items[i].colour = colour;
        try m.syncColours();
        m.revision += 1;
    }

    /// Makes fill style `style` take colour `colour` (`.none`: keep its
    /// value as its own).
    pub fn setFillColour(m: *Model, style: ObjectId, colour: ObjectId) Error!void {
        const i = m.fillStyleIndex(style) orelse return error.NoSuchStyle;
        if (colour != .none and m.colourIndex(colour) == null) return error.NoSuchObject;
        m.fill_styles.items[i].colour = colour;
        try m.syncColours();
        m.revision += 1;
    }

    /// Stroke style `style` takes the colour named `name` (`colourByName`):
    /// one step.
    pub fn setStrokeColourByName(m: *Model, style: ObjectId, name: []const u8) Error!void {
        if (m.strokeStyleIndex(style) == null) return error.NoSuchStyle;
        try m.setStrokeColour(style, try m.colourByName(name));
    }

    /// Fill style `style` takes the colour named `name`: one step.
    pub fn setFillColourByName(m: *Model, style: ObjectId, name: []const u8) Error!void {
        if (m.fillStyleIndex(style) == null) return error.NoSuchStyle;
        try m.setFillColour(style, try m.colourByName(name));
    }

    /// Puts each named colour's value into the pens and fill styles that
    /// take it (as sRGB, the space they draw in for now), and redraws
    /// their ink and fills.
    fn syncColours(m: *Model) Error!void {
        for (m.stroke_styles.items) |*st| if (m.colourIndex(st.colour)) |ci| {
            st.stroke.color = withAlpha(m.colours.items[ci].value.toSrgb(), st.stroke.color.a);
        };
        for (m.fill_styles.items) |*st| if (m.colourIndex(st.colour)) |ci| {
            st.color = withAlpha(m.colours.items[ci].value.toSrgb(), st.color.a);
        };
        try m.syncSketchFigures(.none);
    }

    fn withAlpha(c: art_.Color, alpha: u8) art_.Color {
        var o = c;
        o.a = alpha;
        return o;
    }

    /// A new paragraph style. Returns its ID.
    pub fn addParagraphStyle(m: *Model, name: []const u8, style: ParagraphStyle) Error!ParaId {
        try checkParagraph(style);
        var s = style;
        s.id = m.newId();
        try m.paragraph_styles.append(m.a(), s);
        try m.nameItem(&m.paragraph_styles.items[m.paragraph_styles.items.len - 1], name);
        m.revision += 1;
        return s.id;
    }

    /// Changes paragraph style `id` (its name too): every paragraph in it
    /// follows.
    pub fn setParagraphStyle(m: *Model, id: ParaId, style: ParagraphStyle) Error!void {
        const i = m.paraIndex(id) orelse return error.NoSuchStyle;
        try checkParagraph(style);
        var s = style;
        s.id = id;
        m.paragraph_styles.items[i] = s;
        m.revision += 1;
    }

    /// The record of style `id` (text, paragraph, pen or fill), for the
    /// walk to pass over: its own ID is no use of it.
    fn styleRecord(m: *Model, id: ObjectId) ?*const anyopaque {
        if (m.styleIndex(id)) |i| return @ptrCast(&m.styles.items[i]);
        if (m.paraIndex(id)) |i| return @ptrCast(&m.paragraph_styles.items[i]);
        if (m.strokeStyleIndex(id)) |i| return @ptrCast(&m.stroke_styles.items[i]);
        if (m.fillStyleIndex(id)) |i| return @ptrCast(&m.fill_styles.items[i]);
        return null;
    }

    /// What uses style `id`: how many references, and the named things
    /// they are in (Mnemopyx, 2026-12-15: show what depends on a style).
    pub fn usesOfStyle(m: *const Model, id: ObjectId) id_users.Visit {
        const mm: *Model = @constCast(m);
        var v: id_users.Visit = .{ .id = id, .skip = mm.styleRecord(id) };
        id_users.walkModel(Model, mm, &v);
        return v;
    }

    /// Removes style `id` (text, paragraph, pen or fill), its users moved
    /// onto style `to` of the same kind (the document's default; Mnemopyx,
    /// 2026-12-15).
    pub fn removeStyle(m: *Model, id: ObjectId, to: ObjectId) Error!void {
        if (id == to) return error.BadValue;
        if (m.styleIndex(id)) |i| {
            if (m.styleIndex(to) == null) return error.NoSuchStyle;
            _ = m.styles.orderedRemove(i);
        } else if (m.paraIndex(id)) |i| {
            if (m.paraIndex(to) == null) return error.NoSuchStyle;
            _ = m.paragraph_styles.orderedRemove(i);
        } else if (m.strokeStyleIndex(id)) |i| {
            if (m.strokeStyleIndex(to) == null) return error.NoSuchStyle;
            _ = m.stroke_styles.orderedRemove(i);
        } else if (m.fillStyleIndex(id)) |i| {
            if (m.fillStyleIndex(to) == null) return error.NoSuchStyle;
            _ = m.fill_styles.orderedRemove(i);
        } else return error.NoSuchStyle;
        var v: id_users.Visit = .{ .id = id, .to = to };
        id_users.walkModel(Model, m, &v);
        try m.syncSketchFigures(.none);
        m.revision += 1;
    }

    /// A copy of text style `id` named `name`: its size, base, faces and
    /// rules, its own from now on.
    pub fn copyStyle(m: *Model, id: StyleId, name: []const u8) Error!StyleId {
        const src = m.textStyle(id).*;
        const nid = m.newId();
        var st: TextStyle = .{ .id = nid, .base = src.base, .cap_height = src.cap_height, .em_size = src.em_size, .line_pitch = src.line_pitch };
        try st.faces.appendSlice(m.a(), src.faces.items);
        try st.rules.appendSlice(m.a(), src.rules.items);
        try m.styles.append(m.a(), st);
        try m.nameItem(&m.styles.items[m.styles.items.len - 1], name);
        m.revision += 1;
        return nid;
    }

    /// A copy of paragraph style `id` named `name`.
    pub fn copyParagraphStyle(m: *Model, id: ParaId, name: []const u8) Error!ParaId {
        const ps = (m.paraStyle(id) orelse return error.NoSuchStyle).*;
        return m.addParagraphStyle(name, ps);
    }

    /// A new style template holding text style `text`, paragraph style
    /// `paragraph` and leading `leading`. Returns its ID.
    pub fn addStyleTemplate(m: *Model, name: []const u8, text: StyleId, paragraph: ?ParaId, leading: ?Leading) Error!ObjectId {
        if (m.styleIndex(text) == null) return error.NoSuchStyle;
        if (paragraph) |p| if (m.paraIndex(p) == null) return error.NoSuchStyle;
        const id = m.newId();
        try m.templates.append(m.a(), .{ .id = id, .text = text, .paragraph = paragraph, .leading = leading });
        try m.nameItem(&m.templates.items[m.templates.items.len - 1], try m.a().dupe(u8, name));
        m.revision += 1;
        return id;
    }

    /// A new text style based on `base` (its faces and rules come from
    /// it) at its size, named `name`: an override of it.
    pub fn deriveStyle(m: *Model, base: StyleId, name: []const u8) Error!StyleId {
        const src = m.textStyle(base).*;
        const nid = m.newId();
        try m.styles.append(m.a(), .{ .id = nid, .base = base, .cap_height = src.cap_height, .em_size = src.em_size, .line_pitch = src.line_pitch });
        try m.nameItem(&m.styles.items[m.styles.items.len - 1], try m.a().dupe(u8, name));
        m.revision += 1;
        return nid;
    }

    /// Sets style template `id`'s leading (null: its font's own).
    pub fn setTemplateLeading(m: *Model, id: ObjectId, leading: ?Leading) Error!void {
        const t = m.styleTemplate(id) orelse return error.NoSuchObject;
        t.leading = leading;
        m.revision += 1;
    }

    /// Assigns style template `heading` (none: no assignment) to
    /// paragraphs of kind `kind` in flows made from template `id`.
    pub fn setHeadingStyle(m: *Model, id: ObjectId, kind: ParaKind, heading: ObjectId) Error!void {
        if (heading != .none and m.styleTemplate(heading) == null) return error.NoSuchObject;
        const t = m.styleTemplate(id) orelse return error.NoSuchObject;
        switch (kind) {
            .body => return error.NoSuchObject,
            .heading_1 => t.heading_1 = heading,
            .heading_2 => t.heading_2 = heading,
            .heading_3 => t.heading_3 = heading,
        }
        m.revision += 1;
    }

    /// The style template a paragraph of kind `kind` in flow `f` is set
    /// in, when its flow's template assigns one.
    pub fn headingTemplate(m: *const Model, f: *const Flow, kind: ParaKind) ?*StyleTemplate {
        if (kind == .body) return null;
        const t = m.styleTemplate(f.template) orelse return null;
        return m.styleTemplate(t.heading(kind));
    }

    /// Heading styles made for template `id`'s levels that have none: a
    /// "Heading N" template each, its text style based on the template's
    /// (larger, in the bold of its text face's family when it names one)
    /// and a paragraph style with room above and below.
    pub fn addHeadingStyles(m: *Model, id: ObjectId) Error!void {
        const base = m.styleTemplate(id) orelse return error.NoSuchObject;
        const text = base.text;
        if (m.styleIndex(text) == null) return error.NoSuchStyle;
        const base_para: ParagraphStyle = if (base.paragraph) |p| (if (m.paraStyle(p)) |ps| ps.* else .{}) else .{};
        // The family its text is set in, through its bases.
        var family: ?[]const u8 = null;
        var sid = text;
        var depth: usize = 0;
        while (sid != .none and depth < 32 and m.styleIndex(sid) != null) : (depth += 1) {
            const st = m.textStyle(sid);
            if (st.face("text")) |f| {
                family = f.family;
                break;
            }
            sid = st.base;
        }
        const levels = [_]struct { kind: ParaKind, scale: f64, name: []const u8 }{
            .{ .kind = .heading_1, .scale = 1.6, .name = "Heading 1" },
            .{ .kind = .heading_2, .scale = 1.3, .name = "Heading 2" },
            .{ .kind = .heading_3, .scale = 1.12, .name = "Heading 3" },
        };
        for (levels) |l| {
            if ((m.styleTemplate(id) orelse return error.NoSuchObject).heading(l.kind) != .none) continue;
            const st = try m.deriveStyle(text, l.name);
            const cap = m.textStyle(text).cap_height * l.scale;
            m.textStyle(st).cap_height = cap;
            if (m.textStyle(text).em_size) |em| m.textStyle(st).em_size = em * l.scale;
            if (family) |fam| try m.setStyleFace(st, "text", .{ .family = fam, .style = "Bold" });
            var ps = base_para;
            ps.id = .none;
            ps.next = null;
            ps.first = 0;
            ps.space_before = cap * 1.2;
            ps.space_after = cap * 0.5;
            const pid = try m.addParagraphStyle(l.name, ps);
            const tid = try m.addStyleTemplate(l.name, st, pid, null);
            try m.setHeadingStyle(id, l.kind, tid);
        }
    }

    /// Makes template `template` flow `id`'s, its styles left as they are
    /// (a flow with none given one holding its own, for heading styles).
    pub fn setFlowTemplate(m: *Model, id: ObjectId, template: ObjectId) Error!void {
        if (template != .none and m.styleTemplate(template) == null) return error.NoSuchObject;
        const f = try m.flowById(id);
        f.template = template;
        m.revision += 1;
    }

    /// The leading flow `f` comes to: its own, else its template's.
    pub fn flowLeading(m: *const Model, f: *const Flow) ?Leading {
        if (f.leading) |l| return l;
        if (m.styleTemplate(f.template)) |t| return t.leading;
        return null;
    }

    /// Renames style template `id`.
    pub fn renameStyleTemplate(m: *Model, id: ObjectId, name: []const u8) Error!void {
        const t = m.styleTemplate(id) orelse return error.NoSuchObject;
        try m.nameItem(t, try m.a().dupe(u8, name));
        m.revision += 1;
    }

    /// Style template `id`, if it is one.
    pub fn styleTemplate(m: *const Model, id: ObjectId) ?*StyleTemplate {
        for (m.templates.items) |*t| if (t.id == id) return t;
        return null;
    }

    /// Sets flow `id`'s style: its text style, the paragraph settings its
    /// paragraphs in no style take, its leading, and the template it came
    /// from. Its runs in its old text style move to the new one.
    pub fn setFlowStyle(m: *Model, id: ObjectId, text: StyleId, paragraph: ?ParaId, leading: ?Leading, template: ObjectId) Error!void {
        const fi = m.flowIndex(id) orelse return error.NoSuchObject;
        if (m.styleIndex(text) == null) return error.NoSuchStyle;
        if (paragraph) |p| if (m.paraIndex(p) == null) return error.NoSuchStyle;
        const f = m.flows.items[fi];
        const old = f.style;
        if (old != .none and old != text) for (f.items.items) |*it| switch (it.what) {
            .run => |*r| if (r.style == old) {
                r.style = text;
            },
            else => {},
        };
        f.style = text;
        // Its tracks take it for new runs.
        var track_it6 = f.trackIds();
        while (track_it6.next()) |tid| if (m.trackById(tid)) |tr| {
            const rg = &m.regionsIn(tr.parent)[tr.region];
            if (rg.style != null) rg.style = text;
        };
        f.paragraph_default = paragraph;
        f.leading = leading;
        f.template = template;
        m.revision += 1;
    }

    /// The first "Paragraph N" no paragraph style uses yet.
    pub fn nextParagraphStyleName(m: *const Model, buf: []u8) []const u8 {
        return m.freshName(buf, .paragraph_styles, "Paragraph");
    }

    /// Inserts a paragraph separator at position `index` of a track: the
    /// paragraph before it ends, and the one after it is set in `style`
    /// (null: the track's).
    pub fn insertParagraph(m: *Model, parent: Parent, region: usize, index: usize, style: ?ParaId) Error!void {
        if (style) |id| if (m.paraIndex(id) == null) return error.NoSuchStyle;
        try m.place(parent, region, index, .{ .what = .{ .paragraph = .{ .style = style } } });
    }

    /// Where the paragraph holding item `index` of a track takes its
    /// style from: the separator before it, or (null) the track.
    pub fn paragraphStart(m: *const Model, parent: Parent, region: usize, index: usize) ?usize {
        const items = m.flowItems(parent, region);
        var k = @min(index, items.len);
        while (k > 0) {
            k -= 1;
            if (items[k].what == .paragraph) return k;
        }
        return null;
    }

    /// The paragraph style of the paragraph holding item `index`.
    pub fn paragraphStyleAt(m: *const Model, parent: Parent, region: usize, index: usize) ?ParaId {
        const f = m.trackFlow(parent, region) orelse return null;
        const k = m.paragraphStart(parent, region, index) orelse return f.paragraph;
        return f.items.items[k].what.paragraph.style;
    }

    /// The kind of the paragraph holding item `index` of a track.
    pub fn paraKindAt(m: *const Model, parent: Parent, region: usize, index: usize) ParaKind {
        const f = m.trackFlow(parent, region) orelse return .body;
        const k = m.paragraphStart(parent, region, index) orelse return f.first_kind;
        return f.items.items[k].what.paragraph.kind;
    }

    /// Makes the paragraph holding item `index` of a track of kind
    /// `kind` (a heading of a level, or body text), at its separator or,
    /// for the first, on its flow.
    pub fn setParaKindAt(m: *Model, parent: Parent, region: usize, index: usize, kind: ParaKind) Error!void {
        const f = m.flowOf(parent, region);
        if (m.paragraphStart(parent, region, index)) |k| {
            f.items.items[k].what.paragraph.kind = kind;
        } else f.first_kind = kind;
        m.revision += 1;
    }

    /// Sets the paragraph style of the paragraph holding item `index`
    /// (null: none), at its separator or, for the first, on the track.
    pub fn setParagraphAt(m: *Model, parent: Parent, region: usize, index: usize, style: ?ParaId) Error!void {
        if (style) |id| if (m.paraIndex(id) == null) return error.NoSuchStyle;
        const f = m.flowOf(parent, region);
        if (m.paragraphStart(parent, region, index)) |k| {
            f.items.items[k].what.paragraph.style = style;
        } else f.paragraph = style;
        m.revision += 1;
    }

    /// Joins item `index` of a track to the next one, or parts them: with
    /// `bind`, no break falls between them, so they move as one group.
    pub fn setBind(m: *Model, parent: Parent, region: usize, index: usize, bind: bool) Error!void {
        const items = m.flow(parent, region).items;
        if (index + 1 >= items.len) return error.NoSuchItem;
        items[index].bind = bind;
        m.revision += 1;
    }

    /// Sets the gap before flow item `index`, u (in its track's pitch).
    pub fn setItemGap(m: *Model, parent: Parent, region: usize, index: usize, gap: f64) Error!void {
        if (!(gap >= 0)) return error.BadSize;
        const items = m.flow(parent, region).items;
        if (index >= items.len) return error.NoSuchItem;
        items[index].gap = gap;
        m.revision += 1;
    }

    /// Renames track `region` of `panel`.
    pub fn renameRegion(m: *Model, parent: Parent, region: usize, name: []const u8) Error!void {
        if (!m.hasParent(parent) or region >= m.regionsIn(parent).len) return error.NoSuchItem;
        if (name.len == 0) return error.BadValue;
        // A caption's track is the caption: renamed with it.
        const cap = m.regionsIn(parent)[region].caption;
        if (cap != .none and m.captionWithId(cap) != null) return m.renameCaption(cap, name);
        try m.setName(m.regionsIn(parent)[region].id, name);
        m.revision += 1;
    }

    /// Names the keys of the flow track `region` of `panel` is in, in flow
    /// order, `prefix`1, `prefix`2 … (spacers left out). Refused, changing
    /// nothing, when a name would be another key's elsewhere.
    pub fn nameKeysInOrder(m: *Model, parent: Parent, region: usize, prefix: []const u8) Error!usize {
        if (prefix.len == 0) return error.BadValue;
        const al = m.arena.child_allocator;
        var keys: std.ArrayList(TileId) = .empty;
        defer keys.deinit(al);
        for (m.flowItems(parent, region)) |item| if (item.tileOf()) |t| {
            if (m.tileConst(t).removed or m.proto(m.tileConst(t).prototype).spacer) continue;
            try keys.append(al, t);
        };
        var buf: [64]u8 = undefined;
        for (keys.items, 1..) |_, n| {
            const name = std.fmt.bufPrint(&buf, "{s}{d}", .{ prefix, n }) catch return error.BadValue;
            if (m.findTile(name)) |other| if (std.mem.indexOfScalar(TileId, keys.items, other) == null) return error.DuplicateDesignator;
        }
        for (keys.items, 1..) |t, n| {
            const name = std.fmt.bufPrint(&buf, "{s}{d}", .{ prefix, n }) catch unreachable;
            m.tile(t).designator = try m.a().dupe(u8, name);
        }
        m.revision += 1;
        return keys.items.len;
    }

    /// Names the keys of every flow placed on panel `panel` "<prefix>1",
    /// "<prefix>2" …: its tracks in order, each flow's keys in flow order
    /// (a flow once, from the first of its tracks on the panel), spacers
    /// left out. So a panel of one flow a row is named as one flow through
    /// them all would be. A name that is another key's elsewhere names
    /// none. The count named.
    pub fn nameKeysInPanel(m: *Model, parent: Parent, prefix: []const u8) Error!usize {
        if (prefix.len == 0) return error.BadValue;
        const al = m.arena.child_allocator;
        var keys: std.ArrayList(TileId) = .empty;
        defer keys.deinit(al);
        var seen: std.ArrayList(ObjectId) = .empty;
        defer seen.deinit(al);
        for (m.regionsIn(parent), 0..) |_, ri| {
            const f = m.trackFlow(parent, ri);
            if (f) |fl| {
                if (std.mem.indexOfScalar(ObjectId, seen.items, fl.id) != null) continue;
                try seen.append(al, fl.id);
            }
            for (m.flowItems(parent, ri)) |item| if (item.tileOf()) |t| {
                if (m.tileConst(t).removed or m.proto(m.tileConst(t).prototype).spacer) continue;
                try keys.append(al, t);
            };
        }
        var buf: [64]u8 = undefined;
        for (keys.items, 1..) |_, n| {
            const name = std.fmt.bufPrint(&buf, "{s}{d}", .{ prefix, n }) catch return error.BadValue;
            if (m.findTile(name)) |other| if (std.mem.indexOfScalar(TileId, keys.items, other) == null) return error.DuplicateDesignator;
        }
        for (keys.items, 1..) |t, n| {
            const name = std.fmt.bufPrint(&buf, "{s}{d}", .{ prefix, n }) catch unreachable;
            m.tile(t).designator = try m.a().dupe(u8, name);
        }
        m.revision += 1;
        return keys.items.len;
    }

    /// The index in `panel` of the track with ID `id`.
    pub fn regionIndex(m: *const Model, parent: Parent, id: ObjectId) ?usize {
        if (id == .none) return null;
        for (m.regionsIn(parent), 0..) |r, k| if (r.id == id) return k;
        return null;
    }

    /// The track with ID `id`, on whichever panel.
    pub fn trackById(m: *const Model, id: ObjectId) ?TrackRef {
        if (id == .none) return null;
        for (0..m.parentCount()) |i| {
            const parent = m.parentAt(i);
            for (m.regionsIn(parent), 0..) |r, k| if (r.id == id) return .{ .parent = parent, .region = k };
        }
        return null;
    }

    /// Whether track `region` of `parent` is a reading placement of its
    /// flow (a flow workspace's galley): it shows the whole flow without
    /// being one of the tracks the flow runs through, so it takes nothing
    /// from them, and is never joined, threaded or reassigned.
    pub fn isReading(m: *const Model, parent: Parent, region: usize) bool {
        if (m.trackFlow(parent, region) == null) return false;
        return m.flowPosition(parent, region) == null;
    }

    /// Where track `region` of `panel` comes in its flow's list, if it is
    /// in it.
    fn flowPosition(m: *const Model, parent: Parent, region: usize) ?usize {
        const f = m.trackFlow(parent, region) orelse return null;
        return f.trackIndex(m.regionsIn(parent)[region].id);
    }

    /// The track before track `region` of `panel` in its flow (whose
    /// content goes on into it), on whichever panel, if any.
    pub fn threadBefore(m: *const Model, parent: Parent, region: usize) ?TrackRef {
        const f = m.trackFlow(parent, region) orelse return null;
        var k = m.flowPosition(parent, region) orelse return null;
        while (k > 0) {
            k -= 1;
            if (m.trackById(f.trackAt(k))) |t| return t;
        }
        return null;
    }

    /// The track after track `region` of `panel` in its flow (its content
    /// goes on into it once this one is full), if any.
    pub fn threadAfter(m: *const Model, parent: Parent, region: usize) ?TrackRef {
        const f = m.trackFlow(parent, region) orelse return null;
        const k = m.flowPosition(parent, region) orelse return null;
        for (k + 1..f.trackCount()) |j| if (m.trackById(f.trackAt(j))) |t| return t;
        return null;
    }

    /// The first track of track `region`'s flow (itself when it is the
    /// first, or in none).
    pub fn threadHead(m: *const Model, parent: Parent, region: usize) TrackRef {
        if (m.isReading(parent, region)) return .{ .parent = parent, .region = region };
        const f = m.trackFlow(parent, region) orelse return .{ .parent = parent, .region = region };
        var track_it7 = f.trackIds();
        while (track_it7.next()) |id| if (m.trackById(id)) |t| return t;
        return .{ .parent = parent, .region = region };
    }

    /// The tracks of the flow track `head` is in, in order, into `buf`.
    pub fn thread(m: *const Model, head: TrackRef, buf: []TrackRef) []TrackRef {
        const f = (if (m.isReading(head.parent, head.region)) null else m.trackFlow(head.parent, head.region)) orelse {
            if (buf.len == 0) return buf[0..0];
            buf[0] = head;
            return buf[0..1];
        };
        var n: usize = 0;
        var track_it8 = f.trackIds();
        while (track_it8.next()) |id| {
            if (n >= buf.len) break;
            const t = m.trackById(id) orelse continue;
            buf[n] = t;
            n += 1;
        }
        return buf[0..n];
    }

    fn trackPtr(m: *Model, t: TrackRef) *TileRegion {
        return &m.regionsIn(t.parent)[t.region];
    }

    /// Joins track `to` after track `from`, on one panel (see
    /// `threadTracks`).
    pub fn joinTracks(m: *Model, parent: Parent, from: usize, to: usize) Error!void {
        return m.threadTracks(parent, from, parent, to);
    }

    /// Joins track `to` (of `to_panel`) after track `from` (of
    /// `from_panel`): the flow of `from`'s thread goes on into `to` (and
    /// the thread `to` starts, if it starts one) before whatever followed
    /// `from`, on this panel or another. What `to`'s thread held is added
    /// to the end of the flow, as a new paragraph. Both must run the same
    /// way, and `to` must start its thread and not be in `from`'s.
    pub fn threadTracks(m: *Model, from_parent: Parent, from: usize, to_parent: Parent, to: usize) Error!void {
        if (!m.hasParent(from_parent) or !m.hasParent(to_parent)) return error.NoSuchRow;
        if (from >= m.regionsIn(from_parent).len or to >= m.regionsIn(to_parent).len) return error.NoSuchRow;
        if (m.isReading(from_parent, from) or m.isReading(to_parent, to)) return error.BadJoin;
        const f: TrackRef = .{ .parent = from_parent, .region = from };
        const t: TrackRef = .{ .parent = to_parent, .region = to };
        if (m.trackPtr(f).major() != m.trackPtr(t).major()) return error.BadJoin;
        if (m.threadBefore(to_parent, to) != null) return error.BadJoin;
        const fi = m.trackFlowIndex(from_parent, from) orelse return error.BadJoin;
        const gi = m.trackFlowIndex(to_parent, to) orelse return error.BadJoin;
        if (fi == gi) return error.BadJoin;
        // `to`'s flow's tracks go in after `from`, its content after the
        // flow's, as a new paragraph; its flow goes.
        const at = (m.flowPosition(from_parent, from) orelse return error.BadJoin) + 1;
        const g = m.flows.items[gi];
        // Out of `to`'s flow first: a sequence holds a track once.
        const moving = try m.a().alloc(ObjectId, g.trackCount());
        g.order.s.slice(0, moving);
        while (m.flows.items[gi].trackCount() > 0) m.flowRemoveTrack(gi, 0);
        try m.flowInsertTracks(fi, at, moving);
        const into = m.flows.items[fi];
        if (g.items.items.len > 0) {
            if (into.items.items.len > 0) try into.items.append(m.a(), .{ .what = .{ .paragraph = .{ .style = g.paragraph, .kind = g.first_kind } } });
            try into.items.appendSlice(m.a(), g.items.items);
        }
        const fid = into.id;
        for (moving) |id| if (m.trackById(id)) |tr| {
            m.trackPtr(tr).flow = fid;
        };
        _ = m.flows.orderedRemove(gi);
        m.revision += 1;
    }

    /// Takes track `region` out of its thread: the tracks either side are
    /// joined, and the flow stays whole on the thread (on the next track
    /// when `region` held it); what no longer fits overflows the last.
    pub fn unjoinTrack(m: *Model, parent: Parent, region: usize) Error!void {
        if (!m.hasParent(parent) or region >= m.regionsIn(parent).len) return error.NoSuchRow;
        if (m.isReading(parent, region)) return error.BadJoin;
        const before = m.threadBefore(parent, region);
        const after = m.threadAfter(parent, region);
        if (before == null and after == null) return error.BadJoin;
        // Its flow keeps the content (starting in the next track, when it
        // started in this one); the track gets a flow of its own, empty.
        const fi = m.trackFlowIndex(parent, region).?;
        const k = m.flowPosition(parent, region).?;
        m.flowRemoveTrack(fi, k);
        const indent = m.flows.items[fi].indent;
        const r = &m.regionsIn(parent)[region];
        const ni = try m.newFlow(m.nameOf(r), r.id);
        m.flows.items[ni].indent = indent;
        m.regionsIn(parent)[region].flow = m.flows.items[ni].id;
        m.revision += 1;
    }

    /// Sets how a track's segments hold their content: its alignment, the
    /// indent after hard breaks (u), and the gap between segments the path
    /// continues to (u).
    pub fn setTrackFlow(m: *Model, parent: Parent, region: usize, alignment: Align, indent: f64, gap: f64) Error!void {
        if (!(indent >= 0) or !(gap >= 0)) return error.BadSize;
        const r = &m.regionsIn(parent)[region];
        r.alignment = alignment;
        r.gap = gap;
        m.flowOf(parent, region).indent = indent;
        m.revision += 1;
    }

    /// Inserts a run of markup (text, an equation, or both) at position
    /// `index` of a track.
    pub fn insertRun(m: *Model, parent: Parent, region: usize, index: usize, run: Run) Error!void {
        try m.place(parent, region, index, .{ .what = .{ .run = run } });
    }

    /// Sets the markup of the run at position `index` of a track.
    pub fn setRunContent(m: *Model, parent: Parent, region: usize, index: usize, content: []const u8) Error!void {
        const items = m.flow(parent, region).items;
        if (index >= items.len or items[index].what != .run) return error.NoSuchItem;
        items[index].what.run.content = try m.a().dupe(u8, content);
        m.revision += 1;
    }

    // Editing a flow in place ------------------------------------------------
    //
    // As a word processor does: text typed in at a place, a range deleted,
    // a line or paragraph broken. Within a run the markup stays whole (see
    // `edit`): only characters are removed, and a run split in two keeps
    // what each part reads as.

    fn runAt(m: *Model, parent: Parent, region: usize, index: usize) ?*Run {
        const items = m.flow(parent, region).items;
        if (index >= items.len or items[index].what != .run) return null;
        return &items[index].what.run;
    }

    /// Types plain `text` in at `at` (newlines break paragraphs): into the
    /// run there, else onto the end of the run before, else as a new run in
    /// `style`. Returns the place after it.
    pub fn insertText(m: *Model, parent: Parent, region: usize, at: FlowPos, text: []const u8, style: StyleId) Error!FlowPos {
        return m.insertSource(parent, region, at, text, style, false);
    }

    /// As `insertText`, but `markup` is a legend's source (one line of it,
    /// emphasis and all: copied text pasted), put in as it is.
    pub fn insertMarkup(m: *Model, parent: Parent, region: usize, at: FlowPos, markup: []const u8, style: StyleId) Error!FlowPos {
        return m.insertSource(parent, region, at, markup, style, true);
    }

    fn insertSource(m: *Model, parent: Parent, region: usize, at: FlowPos, text: []const u8, style: StyleId, markup: bool) Error!FlowPos {
        // Markdown pipe tables in it (two rows or more, each starting
        // with `|`): the first put in as a table, the text round it as text.
        {
            var line_start: usize = 0;
            var b: ?usize = null;
            var e: usize = 0;
            var rows: usize = 0;
            var found = false;
            while (line_start <= text.len) {
                const k = std.mem.indexOfScalarPos(u8, text, line_start, '\n') orelse text.len;
                if (FlowTable.isPipeRow(text[line_start..k])) {
                    if (b == null) b = line_start;
                    rows += 1;
                    e = k;
                } else {
                    if (b != null and rows >= 2) {
                        found = true;
                        break;
                    }
                    b = null;
                    rows = 0;
                }
                line_start = k + 1;
            }
            if (b != null and rows >= 2) found = true;
            if (found) {
                var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
                defer scratch.deinit();
                var lines: std.ArrayList([]const u8) = .empty;
                var it = std.mem.splitScalar(u8, text[b.?..e], '\n');
                while (it.next()) |l| try lines.append(scratch.allocator(), l);
                var pos = at;
                const before = std.mem.trimEnd(u8, text[0..b.?], "\r\n");
                if (before.len > 0) pos = try m.insertSource(parent, region, pos, before, style, markup);
                if (try FlowTable.parseMarkdown(scratch.allocator(), lines.items)) |t| pos = try m.insertTable(parent, region, pos, t);
                const rest = std.mem.trimStart(u8, text[e..], "\r\n");
                if (rest.len > 0) pos = try m.insertSource(parent, region, pos, rest, style, markup);
                return pos;
            }
        }
        var pos = at;
        var lines = std.mem.splitScalar(u8, text, '\n');
        var first = true;
        while (lines.next()) |line_raw| {
            if (!first) pos = try m.breakAt(parent, region, pos, true);
            first = false;
            const line = std.mem.trimEnd(u8, line_raw, "\r");
            if (line.len == 0) continue;
            var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
            defer scratch.deinit();
            const esc = if (markup) line else try edit_.escapeIn(scratch.allocator(), line, m.markupOf(parent, region));
            const items = m.flow(parent, region).items;
            if (pos.index > items.len) return error.NoSuchItem;
            var here = m.runAt(parent, region, pos.index);
            const before = if (pos.index > 0) m.runAt(parent, region, pos.index - 1) else null;
            // In a Native flow, text typed between two runs goes on the end
            // of the one before (keeping its marks), unless the caret is
            // in an empty run made to type into.
            if (m.markupOf(parent, region) == .native and pos.offset == 0 and before != null and !before.?.equation and here != null and here.?.content.len > 0) here = null;
            if (here != null and !(here.?.equation and pos.offset == 0)) {
                // Into the run at the place (inside an equation, into it).
                const r = here.?;
                const o = @min(pos.offset, r.content.len);
                r.content = try std.mem.concat(m.a(), u8, &.{ r.content[0..o], esc, r.content[o..] });
                pos = .{ .index = pos.index, .offset = @intCast(o + esc.len) };
            } else if (pos.offset == 0 and before != null and !before.?.equation) {
                // Onto the end of the run before, unless it is an equation.
                const r = before.?;
                r.content = try std.mem.concat(m.a(), u8, &.{ r.content, esc });
            } else {
                try m.place(parent, region, pos.index, .{ .what = .{ .run = .{ .style = style, .content = try m.a().dupe(u8, esc) } } });
                pos = .{ .index = pos.index + 1 };
            }
            // At the end of a run: the place before what follows it.
            if (m.runAt(parent, region, pos.index)) |r| if (pos.offset >= r.content.len) {
                pos = .{ .index = pos.index + 1 };
            };
        }
        m.revision += 1;
        return pos;
    }

    /// Deletes what lies between `from` and `to` (either way round): the
    /// characters of the runs at either end, and every item between; runs
    /// left side by side in one style are joined. Returns where it was.
    pub fn deleteRange(m: *Model, parent: Parent, region: usize, from: FlowPos, to: FlowPos) Error!FlowPos {
        var f = from;
        var t = to;
        if (t.index < f.index or (t.index == f.index and t.offset < f.offset)) std.mem.swap(FlowPos, &f, &t);
        var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
        defer scratch.deinit();
        const sa = scratch.allocator();
        const len = m.flow(parent, region).items.len;
        if (f.index > len or t.index > len) return error.NoSuchItem;
        if (f.index == t.index) {
            if (m.runAt(parent, region, f.index)) |r| if (t.offset > f.offset) {
                r.content = try m.a().dupe(u8, try edit_.deleteChars(sa, r.content, f.offset, t.offset, r.equation));
                // Nothing left of it: it goes.
                if (!try edit_.hasChars(sa, r.content, r.equation)) {
                    try m.removeAt(parent, region, f.index);
                    f.offset = 0;
                }
            };
            m.revision += 1;
            return f;
        }
        // The start of the run the range ends in.
        if (t.offset > 0) if (m.runAt(parent, region, t.index)) |r| {
            r.content = try m.a().dupe(u8, try edit_.deleteChars(sa, r.content, 0, t.offset, r.equation));
        };
        // The end of the run it starts in.
        var keep = f.index;
        if (f.offset > 0) if (m.runAt(parent, region, f.index)) |r| {
            r.content = try m.a().dupe(u8, try edit_.deleteChars(sa, r.content, f.offset, @intCast(r.content.len), r.equation));
            keep = f.index + 1;
        };
        // Every item between.
        var k = t.index;
        while (k > keep) {
            k -= 1;
            try m.removeAt(parent, region, k);
        }
        var result: FlowPos = if (f.offset > 0) f else .{ .index = keep };
        // Runs left side by side, in one style: one run.
        if (keep > 0) if (m.runAt(parent, region, keep - 1)) |a_run| if (m.runAt(parent, region, keep)) |b_run| {
            if (a_run.style == b_run.style and a_run.marks.eql(b_run.marks) and !a_run.equation and !b_run.equation) {
                const joined_at: u32 = @intCast(a_run.content.len);
                a_run.content = try std.mem.concat(m.a(), u8, &.{ a_run.content, b_run.content });
                try m.removeAt(parent, region, keep);
                if (f.offset == 0) result = .{ .index = keep - 1, .offset = joined_at };
            }
        };
        // A run left with nothing in it goes.
        if (m.runAt(parent, region, result.index)) |r| if (!try edit_.hasChars(sa, r.content, r.equation)) {
            try m.removeAt(parent, region, result.index);
            result.offset = 0;
        };
        if (m.runAt(parent, region, result.index)) |r| if (result.offset >= r.content.len and result.offset > 0) {
            result = .{ .index = result.index + 1 };
        };
        m.revision += 1;
        return result;
    }

    /// Sets emphasis `which` (bold or italic) on the text between `from`
    /// and `to`, or takes it off (`on` false): in each run of text the
    /// range covers, its characters are tagged (`edit.setEmphasis`);
    /// equations are left alone. With an empty range, the caret is marked:
    /// an empty group to type into (in the run there, else the run before,
    /// else a new run in `style`). Returns the range as it now is (the
    /// caret, twice).
    pub fn setEmphasis(m: *Model, parent: Parent, region: usize, from: FlowPos, to: FlowPos, which: edit_.Emphasis, on: bool, style: StyleId) Error![2]FlowPos {
        const syn = m.markupOf(parent, region);
        if (syn == .native) return m.setMarks(parent, region, from, to, markOf(which), on, style);
        if (syn == .none) return .{ from, to };
        var f = from;
        var t = to;
        if (t.index < f.index or (t.index == f.index and t.offset < f.offset)) std.mem.swap(FlowPos, &f, &t);
        var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
        defer scratch.deinit();
        const sa = scratch.allocator();
        const items = m.flow(parent, region).items;
        if (f.index > items.len or t.index > items.len) return error.NoSuchItem;
        if (f.index == t.index and f.offset == t.offset) {
            // The caret: in the run at it, else at the end of the run before.
            var at = f;
            const here = m.runAt(parent, region, at.index);
            if (here == null or here.?.equation) {
                const before = if (at.index > 0) m.runAt(parent, region, at.index - 1) else null;
                if (at.offset == 0 and before != null and !before.?.equation) {
                    at = .{ .index = at.index - 1, .offset = @intCast(before.?.content.len) };
                } else {
                    try m.place(parent, region, at.index, .{ .what = .{ .run = .{ .style = style, .content = "" } } });
                    at.offset = 0;
                }
            }
            const r = m.runAt(parent, region, at.index).?;
            const e = try edit_.setEmphasisIn(sa, r.content, at.offset, at.offset, which, on, syn);
            r.content = try m.a().dupe(u8, e.src);
            m.revision += 1;
            const p: FlowPos = .{ .index = at.index, .offset = e.from };
            return .{ p, p };
        }
        var rf = f;
        var rt = t;
        var k = f.index;
        while (k <= t.index and k < items.len) : (k += 1) {
            const r = m.runAt(parent, region, k) orelse continue;
            if (r.equation) continue;
            const lo: u32 = if (k == f.index) f.offset else 0;
            const hi: u32 = if (k == t.index) t.offset else @intCast(r.content.len);
            if (hi <= lo) continue;
            const e = try edit_.setEmphasisIn(sa, r.content, lo, hi, which, on, syn);
            r.content = try m.a().dupe(u8, e.src);
            if (k == f.index and f.offset > 0) rf.offset = e.from;
            if (k == t.index) rt.offset = e.to;
        }
        m.revision += 1;
        return .{ rf, rt };
    }

    fn markOf(e: edit_.Emphasis) Mark {
        return if (e == .italic) .emphasis else .strong;
    }

    /// A mark set or cleared on a Native flow's text (`setMark`): a flag,
    /// or the script (superscript, subscript: setting one clears the other).
    pub const Mark = enum { emphasis, strong, underline, strike, sup, sub };

    fn withMark(mk: glyphic.Marks, which: Mark, on: bool) glyphic.Marks {
        var n = mk;
        switch (which) {
            .sup, .sub => n.script = if (on) (if (which == .sup) .sup else .sub) else .none,
            inline else => |w| @field(n, @tagName(w)) = on,
        }
        return n;
    }

    fn hasMark(mk: glyphic.Marks, which: Mark) bool {
        return switch (which) {
            .sup => mk.script == .sup,
            .sub => mk.script == .sub,
            inline else => |w| @field(mk, @tagName(w)),
        };
    }

    /// Mark `which` set (`on`) or cleared over `from`..`to` of a Native
    /// flow's text (the caret: for what is typed there next). Other entry
    /// styles say their marks in their text: nothing changes there.
    pub fn setMark(m: *Model, parent: Parent, region: usize, from: FlowPos, to: FlowPos, which: Mark, on: bool, style: StyleId) Error![2]FlowPos {
        if (m.markupOf(parent, region) != .native) return .{ from, to };
        return m.setMarks(parent, region, from, to, which, on, style);
    }

    /// Whether all the Native text between `from` and `to` has mark `which`
    /// (an empty range: whether text typed there would).
    pub fn markOver(m: *const Model, parent: Parent, region: usize, from: FlowPos, to: FlowPos, which: Mark) bool {
        return m.marksOver(parent, region, from, to, which);
    }

    /// Where `pos` is as an item boundary: the run there split at it if
    /// it falls inside one (the second part a new run with the same style
    /// and marks). Returns the index of the item that starts there.
    fn splitRunAt(m: *Model, parent: Parent, region: usize, pos: FlowPos) Error!usize {
        const r = m.runAt(parent, region, pos.index) orelse return pos.index;
        if (pos.offset == 0) return pos.index;
        if (pos.offset >= r.content.len) return pos.index + 1;
        const tail: Run = .{ .style = r.style, .content = try m.a().dupe(u8, r.content[pos.offset..]), .equation = r.equation, .marks = r.marks };
        r.content = try m.a().dupe(u8, r.content[0..pos.offset]);
        try m.place(parent, region, pos.index + 1, .{ .what = .{ .run = tail } });
        return pos.index + 1;
    }

    /// `setEmphasis` in a Native flow: the runs over the range split at its
    /// ends and mark `flag` set or cleared on them; with an empty range, an
    /// empty run marked so at the caret, to type into.
    fn setMarks(m: *Model, parent: Parent, region: usize, from: FlowPos, to: FlowPos, flag: Mark, on: bool, style: StyleId) Error![2]FlowPos {
        var f = from;
        var t = to;
        if (t.index < f.index or (t.index == f.index and t.offset < f.offset)) std.mem.swap(FlowPos, &f, &t);
        const len = m.flow(parent, region).items.len;
        if (f.index > len or t.index > len) return error.NoSuchItem;
        if (f.index == t.index and f.offset == t.offset) {
            // An empty run made at the caret to type into (by a mark just
            // set there): its marks change, no second one is made.
            if (f.offset == 0) if (m.runAt(parent, region, f.index)) |r| if (r.content.len == 0 and !r.equation) {
                r.marks = withMark(r.marks, flag, on);
                m.revision += 1;
                return .{ f, f };
            };
            // What text typed there would have: the run's it is in or ends.
            const near = m.runAt(parent, region, f.index) orelse if (f.index > 0) m.runAt(parent, region, f.index - 1) else null;
            const marks = withMark(if (near) |r| r.marks else glyphic.Marks{}, flag, on);
            const at = try m.splitRunAt(parent, region, f);
            try m.place(parent, region, at, .{ .what = .{ .run = .{ .style = if (near) |r| r.style else style, .content = "", .marks = marks } } });
            m.revision += 1;
            const p: FlowPos = .{ .index = at };
            return .{ p, p };
        }
        // The end first, so the start's index holds.
        const hi = try m.splitRunAt(parent, region, t);
        const lo = try m.splitRunAt(parent, region, f);
        const end = hi + (lo - f.index);
        const items = m.flow(parent, region).items;
        for (lo..@min(end, items.len)) |k| switch (items[k].what) {
            .run => |*r| if (!r.equation) {
                r.marks = withMark(r.marks, flag, on);
            },
            else => {},
        };
        m.revision += 1;
        return .{ .{ .index = lo }, .{ .index = end } };
    }

    /// Whether all the text between `from` and `to` has emphasis `which`
    /// (with an empty range: whether text typed there would).
    pub fn emphasisOver(m: *const Model, al: Allocator, parent: Parent, region: usize, from: FlowPos, to: FlowPos, which: edit_.Emphasis) Allocator.Error!bool {
        const syn = m.markupOf(parent, region);
        if (syn == .native) return m.marksOver(parent, region, from, to, markOf(which));
        var f = from;
        var t = to;
        if (t.index < f.index or (t.index == f.index and t.offset < f.offset)) std.mem.swap(FlowPos, &f, &t);
        const items = m.flowItems(parent, region);
        const runOf = struct {
            fn g(its: []const Item, k: usize) ?Run {
                if (k >= its.len or its[k].what != .run or its[k].what.run.equation) return null;
                return its[k].what.run;
            }
        }.g;
        if (f.index == t.index and f.offset == t.offset) {
            if (runOf(items, f.index)) |r| return edit_.emphasisAtIn(al, r.content, f.offset, which, syn);
            if (f.offset == 0 and f.index > 0) if (runOf(items, f.index - 1)) |r| return edit_.emphasisAtIn(al, r.content, @intCast(r.content.len), which, syn);
            return false;
        }
        var any = false;
        var k = f.index;
        while (k <= t.index and k < items.len) : (k += 1) {
            const r = runOf(items, k) orelse continue;
            const lo: u32 = if (k == f.index) f.offset else 0;
            const hi: u32 = if (k == t.index) t.offset else @intCast(r.content.len);
            if (hi <= lo) continue;
            if (!try edit_.emphasisAllIn(al, r.content, lo, hi, which, syn)) return false;
            any = true;
        }
        return any;
    }

    /// `emphasisOver` in a Native flow, by the runs' marks.
    fn marksOver(m: *const Model, parent: Parent, region: usize, from: FlowPos, to: FlowPos, flag: Mark) bool {
        var f = from;
        var t = to;
        if (t.index < f.index or (t.index == f.index and t.offset < f.offset)) std.mem.swap(FlowPos, &f, &t);
        const items = m.flowItems(parent, region);
        const runOf = struct {
            fn g(its: []const Item, k: usize) ?Run {
                if (k >= its.len or its[k].what != .run or its[k].what.run.equation) return null;
                return its[k].what.run;
            }
        }.g;
        if (f.index == t.index and f.offset == t.offset) {
            // An empty run at the caret (made to type into) says; else the
            // run text typed here goes onto.
            if (f.offset == 0) if (runOf(items, f.index)) |r| if (r.content.len == 0) return hasMark(r.marks, flag);
            if (f.offset == 0 and f.index > 0) if (runOf(items, f.index - 1)) |r| return hasMark(r.marks, flag);
            if (runOf(items, f.index)) |r| return hasMark(r.marks, flag);
            return false;
        }
        var any = false;
        var k = f.index;
        while (k <= t.index and k < items.len) : (k += 1) {
            const r = runOf(items, k) orelse continue;
            const lo: u32 = if (k == f.index) f.offset else 0;
            const hi: u32 = if (k == t.index) t.offset else @intCast(r.content.len);
            if (hi <= lo) continue;
            if (!hasMark(r.marks, flag)) return false;
            any = true;
        }
        return any;
    }

    /// Puts the plain letters of the text between `from` and `to` in upper,
    /// lower or title case (`edit.changeCase`); equations, escapes and
    /// commands are left alone. Returns the range as it now is.
    pub fn changeCase(m: *Model, parent: Parent, region: usize, from: FlowPos, to: FlowPos, how: edit_.Case) Error![2]FlowPos {
        var f = from;
        var t = to;
        if (t.index < f.index or (t.index == f.index and t.offset < f.offset)) std.mem.swap(FlowPos, &f, &t);
        var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
        defer scratch.deinit();
        const sa = scratch.allocator();
        const items = m.flow(parent, region).items;
        if (f.index > items.len or t.index > items.len) return error.NoSuchItem;
        var rt = t;
        var k = f.index;
        while (k <= t.index and k < items.len) : (k += 1) {
            const r = m.runAt(parent, region, k) orelse continue;
            if (r.equation) continue;
            const lo: u32 = if (k == f.index) f.offset else 0;
            const hi: u32 = if (k == t.index) t.offset else @intCast(r.content.len);
            if (hi <= lo) continue;
            const c = try edit_.changeCase(sa, r.content, lo, hi, how);
            r.content = try m.a().dupe(u8, c.src);
            if (k == t.index) rt.offset = c.to;
        }
        m.revision += 1;
        return .{ f, rt };
    }

    /// Puts a new, empty equation at `at`, in `style`: inside a run of text
    /// the run is split there (its markup kept whole); inside an
    /// equation's structure, or in an equation, it goes after that run.
    /// Returns the equation's index.
    pub fn insertEquation(m: *Model, parent: Parent, region: usize, at: FlowPos, style: StyleId) Error!usize {
        var index = at.index;
        if (index > m.flow(parent, region).items.len) return error.NoSuchItem;
        if (at.offset > 0) if (m.runAt(parent, region, at.index)) |r| {
            index = at.index + 1;
            if (at.offset < r.content.len and !r.equation) {
                var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
                defer scratch.deinit();
                if (try edit_.splitAtIn(scratch.allocator(), r.content, at.offset, m.markupOf(parent, region))) |parts| {
                    const rs = r.style;
                    const rm = r.marks;
                    r.content = try m.a().dupe(u8, parts[0]);
                    try m.place(parent, region, index, .{ .what = .{ .run = .{ .style = rs, .content = try m.a().dupe(u8, parts[1]), .marks = rm } } });
                }
            }
        };
        try m.place(parent, region, index, .{ .what = .{ .run = .{ .style = style, .content = "", .equation = true } } });
        m.revision += 1;
        return index;
    }

    /// Breaks the flow at `at`: a new paragraph (in the style of the one
    /// it splits) or a line break. Inside a run the run is split, its
    /// markup kept whole; inside an equation's structure the break goes
    /// after the run. Returns the place after the break.
    /// The style a paragraph begun at item `index` of a track takes: the
    /// one it splits, or, begun at that one's end, its next (FrameMaker's
    /// Next ¶ Tag); null for the flow's own.
    pub fn paragraphStyleAfter(m: *Model, parent: Parent, region: usize, index: usize) ?ParaId {
        const here = m.paragraphStyleAt(parent, region, index);
        const f = m.trackFlow(parent, region) orelse return here;
        const items = f.items.items;
        const at_end = index >= items.len or items[index].what == .paragraph;
        if (!at_end) return here;
        const eff = here orelse f.paragraph_default orelse return here;
        const next = (m.paraStyle(eff) orelse return here).next orelse return here;
        return if (next == f.paragraph_default) null else next;
    }

    /// Adds an empty case named `name`; its ID.
    pub fn addCase(m: *Model, name: []const u8) Error!ObjectId {
        const id = m.newId();
        try m.cases.append(m.a(), .{ .id = id });
        try m.nameItem(&m.cases.items[m.cases.items.len - 1], try m.a().dupe(u8, name));
        m.revision += 1;
        return id;
    }

    /// Puts `sort` (null: none) on key `key` of case `id`, its lower or
    /// upper case.
    pub fn setCaseKey(m: *Model, id: ObjectId, key: keyboard.Key, upper: bool, sort: ?Sort) Error!void {
        const c = for (m.cases.items) |*c| {
            if (c.id == id) break c;
        } else return error.NoSuchObject;
        var s = sort;
        if (s) |*v| if (v.* == .text) {
            v.text = try m.a().dupe(u8, v.text);
        };
        var keys = try m.a().alloc(CaseKey, c.keys.len + 1);
        @memcpy(keys[0..c.keys.len], c.keys);
        var n = c.keys.len;
        const at = for (keys[0..n], 0..) |k, i| {
            if (k.key.eql(key)) break i;
        } else blk: {
            keys[n] = .{ .key = key };
            n += 1;
            break :blk n - 1;
        };
        if (upper) keys[at].upper = s else keys[at].lower = s;
        c.keys = keys[0..n];
        m.revision += 1;
    }

    /// Splits the run at `at` when `at` is inside one: where an item put
    /// in at `at` goes (the index after the run, or `at`'s own).
    pub fn splitAt(m: *Model, parent: Parent, region: usize, at: FlowPos) Error!usize {
        if (at.offset == 0) return at.index;
        const r = m.runAt(parent, region, at.index) orelse return at.index;
        if (at.offset < r.content.len) {
            var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
            defer scratch.deinit();
            if (try edit_.splitAtIn(scratch.allocator(), r.content, at.offset, m.markupOf(parent, region))) |parts| {
                const style = r.style;
                const rm = r.marks;
                r.content = try m.a().dupe(u8, parts[0]);
                try m.place(parent, region, at.index + 1, .{ .what = .{ .run = .{ .style = style, .content = try m.a().dupe(u8, parts[1]), .marks = rm } } });
            }
        }
        return at.index + 1;
    }

    pub fn breakAt(m: *Model, parent: Parent, region: usize, at: FlowPos, paragraph: bool) Error!FlowPos {
        var index = at.index;
        if (at.offset > 0) if (m.runAt(parent, region, at.index)) |r| {
            index = at.index + 1;
            if (at.offset < r.content.len) {
                var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
                defer scratch.deinit();
                if (try edit_.splitAtIn(scratch.allocator(), r.content, at.offset, m.markupOf(parent, region))) |parts| {
                    const style = r.style;
                    const rm = r.marks;
                    r.content = try m.a().dupe(u8, parts[0]);
                    try m.place(parent, region, index, .{ .what = .{ .run = .{ .style = style, .content = try m.a().dupe(u8, parts[1]), .marks = rm } } });
                }
            }
        };
        if (paragraph) {
            const style = m.paragraphStyleAfter(parent, region, index);
            try m.insertParagraph(parent, region, index, style);
            return .{ .index = index + 1 };
        }
        const n = try m.insertBreak(parent, region, index);
        return .{ .index = index + n };
    }

    /// Puts table `t` in at `at` as a paragraph of its own (Mnemopyx,
    /// 2026-12-17): the paragraph there broken first unless `at` starts
    /// one, a separator after it in the same paragraph style. Returns the
    /// place after it (the start of the paragraph that follows).
    pub fn insertTable(m: *Model, parent: Parent, region: usize, at: FlowPos, t: FlowTable) Error!FlowPos {
        var pos = at;
        const items0 = m.flow(parent, region).items;
        if (pos.index > items0.len) return error.NoSuchItem;
        const starts = pos.offset == 0 and (pos.index == 0 or items0[pos.index - 1].what == .paragraph);
        // At a paragraph's end: after its separator (none at the flow's
        // end: one made).
        const next = if (pos.offset > 0) pos.index + 1 else pos.index;
        const run_end = pos.offset == 0 or (items0[pos.index].what == .run and pos.offset >= items0[pos.index].what.run.content.len);
        if (!starts and run_end and next < items0.len and items0[next].what == .paragraph) {
            pos = .{ .index = next + 1 };
        } else if (!starts) pos = try m.breakAt(parent, region, pos, true);
        const style = m.paragraphStyleAfter(parent, region, pos.index);
        try m.place(parent, region, pos.index, .{ .what = .{ .table = t } });
        try m.insertParagraph(parent, region, pos.index + 1, style);
        return .{ .index = pos.index + 2 };
    }

    /// Sets cell `cell` (row by row) of the table at item `index` to
    /// markup `text`, the table growing a row if the cell is past it.
    pub fn setTableCell(m: *Model, parent: Parent, region: usize, index: usize, cell: usize, text: []const u8) Error!void {
        const items = m.flow(parent, region).items;
        if (index >= items.len or items[index].what != .table) return error.NoSuchItem;
        const t = &items[index].what.table;
        const cols: usize = @max(1, t.cols);
        const need = @max(t.cells.len, (cell / cols + 1) * cols);
        const cells = try m.a().alloc([]const u8, need);
        for (cells, 0..) |*c, k| c.* = if (k < t.cells.len) t.cells[k] else "";
        cells[cell] = try m.a().dupe(u8, text);
        t.cells = cells;
        m.revision += 1;
    }

    /// Replaces the table at item `index` with `t` (rows or columns added
    /// or removed, its rules, its header).
    pub fn setTable(m: *Model, parent: Parent, region: usize, index: usize, t: FlowTable) Error!void {
        const items = m.flow(parent, region).items;
        if (index >= items.len or items[index].what != .table) return error.NoSuchItem;
        items[index].what.table = try t.dupe(m.a());
        m.revision += 1;
    }

    /// The plain text between `from` and `to` (either way round): the
    /// characters of runs, a newline for each break or paragraph.
    pub fn flowText(m: *Model, gpa: Allocator, parent: Parent, region: usize, from: FlowPos, to: FlowPos) Error![]u8 {
        var f = from;
        var t = to;
        if (t.index < f.index or (t.index == f.index and t.offset < f.offset)) std.mem.swap(FlowPos, &f, &t);
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        const sa = scratch.allocator();
        var out: std.ArrayList(u8) = .empty;
        const items = m.flow(parent, region).items;
        var k = f.index;
        while (k <= t.index and k < items.len) : (k += 1) {
            const lo: u32 = if (k == f.index) f.offset else 0;
            switch (items[k].what) {
                .run => |r| {
                    const hi: u32 = if (k == t.index) t.offset else @intCast(r.content.len);
                    if (hi > lo) try edit_.plainText(sa, r.content, lo, hi, r.equation, &out);
                },
                .hard_break, .paragraph => if (k < t.index) try out.append(sa, '\n'),
                else => {},
            }
        }
        return gpa.dupe(u8, out.items);
    }

    /// Removes item `index` of a track: a blank, run or break, or a tile,
    /// which leaves every track it is in.
    pub fn removeAt(m: *Model, parent: Parent, region: usize, index: usize) Error!void {
        const items = m.flow(parent, region);
        if (index >= items.items.len) return error.NoSuchItem;
        if (items.items[index].tileOf()) |id| {
            m.removeTile(id);
        } else {
            _ = items.orderedRemove(index);
            m.revision += 1;
        }
    }

    /// Sets the length of a track's segments, u, as Fit to tiles does with
    /// the length its longest paragraph needs (see `place.Placed`).
    /// Moves a track region to `origin` (the point it holds, panel mm).
    pub fn moveRegion(m: *Model, parent: Parent, region: usize, origin: geom.Point) Error!void {
        if (!m.hasParent(parent) or region >= m.regionsIn(parent).len) return error.NoSuchItem;
        // Its bends are along and across it: they move with it.
        try m.setPlace(m.regionsIn(parent)[region].id, origin);
        m.revision += 1;
    }

    /// Sets a track region's extent, in its pitch: `along` its tracks and
    /// `across` them (how many tracks deep, fractions allowed).
    /// Sets track `region`'s transform (rotate, skew, scale about its
    /// pivot); its content is set as before, then mapped.
    pub fn setRegionTransform(m: *Model, parent: Parent, region: usize, xf: geom.Transform) Error!void {
        if (!m.hasParent(parent)) return error.NoSuchItem;
        const regs = m.regionsIn(parent);
        if (region >= regs.len) return error.NoSuchItem;
        if (!xf.valid()) return error.BadSize;
        regs[region].xf = xf;
        m.revision += 1;
    }

    /// Chooses the point track `region` turns about, mm from its origin
    /// (null: its centre). It stays drawn where it is: the difference its
    /// transform makes at the new point goes into its shift.
    pub fn setRegionPivot(m: *Model, parent: Parent, region: usize, pivot: ?geom.Point) Error!void {
        if (!m.hasParent(parent)) return error.NoSuchItem;
        const regs = m.regionsIn(parent);
        if (region >= regs.len) return error.NoSuchItem;
        const r = &regs[region];
        const was = r.pivotAt(m.posOf(r));
        r.pivot = pivot;
        const now = r.pivotAt(m.posOf(r));
        // In the frame the transform acts in: after the track's turn.
        const t = (geom.Transform{ .rotate = std.math.degreesToRadians(r.turn) }).linear();
        const d = t.apply(.{ .x = now.x - was.x, .y = now.y - was.y });
        const ld = r.xf.linear().apply(d);
        r.shift.x += ld.x - d.x;
        r.shift.y += ld.y - d.y;
        m.revision += 1;
    }

    pub fn setRegionSize(m: *Model, parent: Parent, region: usize, along: f64, across: f64) Error!void {
        if (!m.hasParent(parent) or region >= m.regionsIn(parent).len) return error.NoSuchItem;
        if (!(along > 0) or !(across > 0)) return error.BadSize;
        const r = &m.regionsIn(parent)[region];
        if (r.major() == .row) {
            r.w = along;
            r.h = across;
        } else {
            r.w = across;
            r.h = along;
        }
        m.revision += 1;
    }

    /// Sets a region's leading (null: its style's own line spacing) and
    /// the baseline-to-baseline distance it comes to, `pitch` mm; the
    /// region keeps its size in mm, its rows re-spaced.
    pub fn setLeading(m: *Model, parent: Parent, region: usize, leading: ?Leading, pitch: f64) Error!void {
        if (!m.hasParent(parent) or region >= m.regionsIn(parent).len) return error.NoSuchItem;
        if (!(pitch > 0.01) or !std.math.isFinite(pitch)) return error.BadSize;
        const r = &m.regionsIn(parent)[region];
        const k = r.pitch / pitch;
        r.w *= k;
        r.h *= k;
        r.gap *= k;
        r.pitch = pitch;
        r.leading = leading;
        m.revision += 1;
    }

    pub fn setSegmentLength(m: *Model, parent: Parent, region: usize, length: f64) Error!void {
        if (!(length > 0)) return error.BadSize;
        const r = &m.regionsIn(parent)[region];
        if (r.major() == .row) r.w = length else r.h = length;
        m.revision += 1;
    }

    /// Older documents' history only: a segment moved by hand, now a
    /// control point where that segment was placed (see `bendPath`).
    pub fn moveSegment(m: *Model, parent: Parent, region: usize, segment: usize, solved: []const Segment, along: f64, across: f64, avoid: []const geom.Box) Error!void {
        _ = avoid;
        if (segment >= solved.len) return error.NoSuchRow;
        const here = solved[segment];
        _ = try m.bendPath(parent, region, here.across, here.along + along, here.across + across);
    }

    /// Older documents' history only: the path now keeps its control points.
    pub fn trimSegments(m: *Model, parent: Parent, region: usize, count: usize) void {
        _ = m;
        _ = parent;
        _ = region;
        _ = count;
    }

    /// Adds a control point to a track's path at (`along`, `across`) u
    /// from its region's origin. Returns its ID.
    pub fn addControlPoint(m: *Model, parent: Parent, region: usize, along: f64, across: f64) Error!ObjectId {
        if (!std.math.isFinite(along) or !std.math.isFinite(across) or across < 0) return error.BadSize;
        const r = &m.regionsIn(parent)[region];
        const id = m.newId();
        try r.path.append(m.a(), .{ .id = id, .along = along, .across = across });
        m.revision += 1;
        return id;
    }

    /// Bends a track's path where a segment attaches to it (`at_across`):
    /// the control point there moves to (`along`, `across`), or one is
    /// made there and moved. The segments after it follow the new shape.
    pub fn bendPath(m: *Model, parent: Parent, region: usize, at_across: f64, along: f64, across: f64) Error!ObjectId {
        if (!std.math.isFinite(along) or !std.math.isFinite(across) or across < 0) return error.BadSize;
        const r = &m.regionsIn(parent)[region];
        for (r.path.items) |*cp| if (@abs(cp.across - at_across) < 1e-6) {
            cp.along = along;
            cp.across = across;
            m.revision += 1;
            return cp.id;
        };
        return m.addControlPoint(parent, region, along, across);
    }

    fn controlPoint(m: *Model, id: ObjectId) ?*ControlPoint {
        for (m.panels.items) |*p| for (p.regions.items) |*r| for (r.path.items) |*cp| if (cp.id == id) return cp;
        return null;
    }

    pub fn moveControlPoint(m: *Model, id: ObjectId, along: f64, across: f64) Error!void {
        if (!std.math.isFinite(along) or !std.math.isFinite(across) or across < 0) return error.BadSize;
        const cp = m.controlPoint(id) orelse return error.NoSuchObject;
        cp.along = along;
        cp.across = across;
        m.revision += 1;
    }

    pub fn removeControlPoint(m: *Model, id: ObjectId) Error!void {
        for (m.panels.items) |*p| for (p.regions.items) |*r| for (r.path.items, 0..) |cp, k| if (cp.id == id) {
            _ = r.path.orderedRemove(k);
            m.revision += 1;
            return;
        };
        return error.NoSuchObject;
    }

    /// The panel and place in its `tiles` of panel tile `id`, if it is one.
    pub fn panelTileOf(m: *const Model, id: TileId) ?struct { panel: usize, index: usize } {
        for (m.panels.items, 0..) |p, pi| for (p.tiles.items, 0..) |pt, k| {
            if (pt.tile == id) return .{ .panel = pi, .index = k };
        };
        return null;
    }

    /// Places a tile of prototype `prototype` (one with `on_panel`) on
    /// panel `panel`, its sketch's origin at `at` (panel frame, mm), its
    /// tracks empty. Returns the tile.
    pub fn placePanelTile(m: *Model, panel: usize, prototype: PrototypeId, at: geom.Point) Error!TileId {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        if (m.protoIndex(prototype) == null) return error.NoSuchPrototype;
        if (m.proto(prototype).on_panel == null) return error.WrongKind;
        if (!std.math.isFinite(at.x) or !std.math.isFinite(at.y)) return error.BadSize;
        var buf: [48]u8 = undefined;
        var pb: [48]u8 = undefined;
        const prefix = designatorPrefix(&pb, m.nameOf(m.proto(prototype)));
        const id = try m.addTile(.{ .designator = m.freeDesignator(prefix, &buf), .prototype = prototype });
        try m.panels.items[panel].tiles.append(m.a(), .{ .tile = id, .at = at });
        try m.syncSketchPanelInk(panel);
        m.revision += 1;
        return id;
    }

    /// A designator prefix from a prototype's name: its letters and digits
    /// ("Jack" for "Jack", "PotKnob" for "Pot knob"), else "T".
    fn designatorPrefix(buf: []u8, name: []const u8) []const u8 {
        var n: usize = 0;
        for (name) |c| {
            if (n == buf.len) break;
            if (std.ascii.isAlphanumeric(c)) {
                buf[n] = c;
                n += 1;
            }
        }
        // Its trailing digits left to the number it gets.
        while (n > 0 and std.ascii.isDigit(buf[n - 1])) n -= 1;
        if (n == 0) return "T";
        return buf[0..n];
    }

    /// Moves panel tile `id` so its sketch's origin is at `at` (its
    /// panel's frame, mm).
    pub fn movePanelTile(m: *Model, id: TileId, at: geom.Point) Error!void {
        const where = m.panelTileOf(id) orelse return error.NoSuchTile;
        if (!std.math.isFinite(at.x) or !std.math.isFinite(at.y)) return error.BadSize;
        m.panels.items[where.panel].tiles.items[where.index].at = at;
        try m.syncSketchPanelInk(where.panel);
        m.revision += 1;
    }

    /// Make tile from an area (the owner, 2026-12-09): what is drawn
    /// wholly inside `area` (panel frame, mm) on sketch panel `panel` (its
    /// sketch's curves and objects, with their ink and fills, and its
    /// plain row tracks, each the only track of its flow) becomes a new
    /// prototype named `name` placed on the panel (`OnPanel`), and the
    /// place it was the prototype's first tile. Its sketch is a new one in
    /// a space of its own, its origin at the area's middle; its tracks are
    /// the tracks taken, their text the tile's. Nothing moves on the
    /// panel. Returns the tile.
    pub fn makePanelTile(m: *Model, panel: usize, area: geom.Box, name: []const u8) Error!TileId {
        if (panel >= m.panels.items.len) return error.NoSuchItem;
        if (!(area.x1 > area.x0 and area.y1 > area.y0)) return error.BadSize;
        if (name.len == 0) return error.BadValue;
        const al = m.a();
        const gpa = m.arena.child_allocator;
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        const sa = scratch.allocator();
        const parent: Parent = .{ .panel = panel };
        const centre: geom.Point = .{ .x = (area.x0 + area.x1) / 2, .y = (area.y0 + area.y1) / 2 };
        // The tracks taken: plain row tracks wholly inside, alone in
        // their flows.
        var takes: std.ArrayList(usize) = .empty;
        for (m.regionsIn(parent), 0..) |r, ri| {
            const b = plainTrackBox(r, m.posOf(r)) orelse continue;
            if (m.trackFlow(parent, ri)) |f| if (f.trackCount() > 1) continue;
            if (within(b, area)) try takes.append(sa, ri);
        }
        // The curves taken: every object (or lone curve) of the panel's
        // sketch drawn wholly inside, in the sketch's frame.
        const p0 = m.panels.items[panel];
        var chosen: std.ArrayList(u32) = .empty;
        var objects: std.ArrayList(sketch_.GroupId) = .empty;
        const psi: ?usize = if (p0.sketch != .none) m.sketchIndex(p0.sketch) else null;
        if (psi) |si| {
            if (m.sketches.items[si].accepted != null) return error.Conflict;
            const sk = &m.sketches.items[si].sketch;
            const off: geom.Point = .{ .x = p0.sketch_at.x - m.posOf(p0).x, .y = p0.sketch_at.y - m.posOf(p0).y };
            const in_sketch: geom.Box = .{ .x0 = area.x0 - off.x, .x1 = area.x1 - off.x, .y0 = area.y0 - off.y, .y1 = area.y1 - off.y };
            const n = sk.geometry.items.len;
            const unit_ok = try sa.alloc(?bool, n);
            @memset(unit_ok, null);
            // Each curve's own box, then each object's verdict over all
            // its members.
            const inside = try sa.alloc(bool, n);
            for (sk.geometry.items, 0..) |g, gi| {
                inside[gi] = false;
                if (g.removed or g.reference) continue;
                var segs: std.ArrayList(geom.Segment) = .empty;
                try sk.appendSegments(sa, g, &segs);
                var b: geom.Box = .empty;
                for (segs.items) |sg| b = b.join(sg.bounds());
                if (segs.items.len == 0) {
                    const q = sk.point(.{ .geom = @intCast(gi), .role = .point }) catch continue;
                    b = .{ .x0 = q.x, .x1 = q.x, .y0 = q.y, .y1 = q.y };
                }
                inside[gi] = !b.isEmpty() and within(b, in_sketch);
            }
            for (sk.geometry.items, 0..) |g, gi| {
                if (g.removed or g.reference) continue;
                const obj = sketch_.composite.objectOf(sk, @intCast(gi)) orelse {
                    if (inside[gi]) try chosen.append(sa, @intCast(gi));
                    continue;
                };
                if (std.mem.indexOfScalar(sketch_.GroupId, objects.items, obj) != null) continue;
                var all = true;
                for (sk.geometry.items, 0..) |h, hi| {
                    if (h.removed or h.reference) continue;
                    if ((sketch_.composite.objectOf(sk, @intCast(hi)) orelse continue) != obj) continue;
                    if (!inside[hi]) all = false;
                }
                if (!all) continue;
                try objects.append(sa, obj);
                for (sk.geometry.items, 0..) |h, hi| {
                    if (h.removed or h.reference) continue;
                    if ((sketch_.composite.objectOf(sk, @intCast(hi)) orelse continue) == obj) try chosen.append(sa, @intCast(hi));
                }
            }
        }
        if (chosen.items.len == 0 and takes.items.len == 0) return error.NoSuchItem;

        // The tile's sketch: the panel's, less what was not taken, moved
        // so its origin is the area's middle.
        var tsk = if (psi) |si| try m.sketches.items[si].sketch.clone(al) else try sketch_.Sketch.init(al);
        if (psi) |si| {
            const p = m.panels.items[panel];
            const off: geom.Point = .{ .x = p.sketch_at.x - m.posOf(p).x, .y = p.sketch_at.y - m.posOf(p).y };
            try dropUnchosen(&tsk, al, chosen.items, objects.items, false);
            if (chosen.items.len > 0) _ = tsk.dragGeoms(al, gpa, chosen.items, .{ .x = off.x - centre.x, .y = off.y - centre.y }) catch {};
            // And the panel's own, less what was.
            try dropUnchosen(&m.sketches.items[si].sketch, al, chosen.items, objects.items, true);
            m.sketches.items[si].version +%= 1;
        }
        const tsid = m.newId();
        var nb: [64]u8 = undefined;
        const sk_name = try al.dupe(u8, m.freshOrSame(&nb, .sketches, name, "Tile"));
        _ = try m.adopt("sketches", .{ .id = tsid, .sketch = tsk });
        try m.nameItem(m.sketches.items[m.sketches.items.len - 1], sk_name);
        const tsi = m.sketches.items.len - 1;
        _ = try m.homeSpace(tsi);
        // Its drawing: the panel drawing's ink and fills on what was
        // taken; the panel's keeps the rest.
        if (psi != null) if (m.panelDrawing(panel)) |pfi| {
            const pf = m.figures.items[pfi];
            var t_inks: std.ArrayList(figure_.Ink) = .empty;
            var p_inks: std.ArrayList(figure_.Ink) = .empty;
            for (pf.inks) |k| try (if (hasGeom(chosen.items, k.geom)) &t_inks else &p_inks).append(al, k);
            var t_fills: std.ArrayList(figure_.Fill) = .empty;
            var p_fills: std.ArrayList(figure_.Fill) = .empty;
            for (pf.fills) |fl| {
                var any = false;
                var every = true;
                for (fl.geoms) |g| if (hasGeom(chosen.items, g)) {
                    any = true;
                } else {
                    every = false;
                };
                for (fl.pieces) |pc| if (hasGeom(chosen.items, pc.geom)) {
                    any = true;
                } else {
                    every = false;
                };
                if (fl.cell) |c| if (hasGeom(chosen.items, c.geom)) {
                    any = true;
                } else {
                    every = false;
                };
                if (any and every) try t_fills.append(al, fl) else if (!any) try p_fills.append(al, fl);
            }
            m.figures.items[pfi].inks = p_inks.items;
            m.figures.items[pfi].fills = p_fills.items;
            const did = m.newId();
            try m.figures.append(al, .{ .id = did, .paths = &.{}, .sketch = tsid, .inks = t_inks.items, .fills = t_fills.items });
            try m.nameItem(&m.figures.items[m.figures.items.len - 1], m.nameOf(pf));
            m.sketches.items[tsi].drawing = did;
        };

        // The prototype: its face the area, its tracks those taken.
        const box: geom.Box = .{ .x0 = area.x0 - centre.x, .x1 = area.x1 - centre.x, .y0 = area.y0 - centre.y, .y1 = area.y1 - centre.y };
        const got = try m.tracksOf(sa, parent, takes.items, area);
        var pnb: [64]u8 = undefined;
        const proto_name = try sa.dupe(u8, m.freshOrSame(&pnb, .prototypes, name, "Tile"));
        const pid = try m.addPrototype(proto_name, .{ .tracks = got.tracks, .on_panel = .{ .sketch = tsid, .box = box } });
        var buf: [48]u8 = undefined;
        var pb: [48]u8 = undefined;
        var made: Tile = .{ .designator = m.freeDesignator(designatorPrefix(&pb, proto_name), &buf), .prototype = pid };
        for (got.flows) |f| try made.flows.append(sa, f);
        const id = try m.addTile(made);
        // The tracks taken leave the panel, last first.
        var j = takes.items.len;
        while (j > 0) {
            j -= 1;
            try m.removeRegion(parent, takes.items[j]);
        }
        try m.panels.items[panel].tiles.append(al, .{ .tile = id, .at = centre });
        try m.syncSketchFigures(tsid);
        if (psi) |si| {
            try m.syncSketchFigures(m.sketches.items[si].id);
            try m.syncSketchPanel(panel);
        }
        try m.syncSketchPanelInk(panel);
        m.revision += 1;
        return id;
    }

    /// A plain row track's box (panel frame), when `r` is one: unturned,
    /// not closed.
    fn plainTrackBox(r: TileRegion, origin: geom.Point) ?geom.Box {
        if (r.ring != null or r.direction != 0 or r.rotation != 0 or r.turn != 0 or !r.xf.isIdentity()) return null;
        return .{ .x0 = origin.x, .x1 = origin.x + r.w * r.pitch, .y0 = origin.y - r.h * r.pitch, .y1 = origin.y };
    }

    /// Make tile on a group (the owner, 2026-12-09: Make tile promotes a
    /// group): group `group`'s line art and plain row tracks, all on one
    /// panel, become a new prototype named `name` placed on that panel
    /// (`OnPanel`, its art its own), and the group's place its first
    /// tile: the art and the tracks' text the tile's, nothing moved. The
    /// group goes with its members. Returns the tile.
    pub fn makeTileFromGroup(m: *Model, group_id: ObjectId, name: []const u8) Error!TileId {
        if (m.group(group_id) == null) return error.NoSuchItem;
        if (name.len == 0) return error.BadValue;
        const al = m.a();
        var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
        defer scratch.deinit();
        const sa = scratch.allocator();
        var ids: std.ArrayList(ObjectId) = .empty;
        try m.leaves(group_id, &ids);
        var panel: ?usize = null;
        var arts: std.ArrayList(usize) = .empty;
        var takes: std.ArrayList(usize) = .empty;
        var area: geom.Box = .empty;
        for (ids.items) |id| {
            const loc = m.locate(id) orelse return error.NoSuchItem;
            const pi = switch (loc) {
                .art => |l| l.panel,
                .region => |l| l.parent.panelIndex() orelse return error.WrongKind,
                .panel => return error.WrongKind,
            };
            if (panel) |q| if (q != pi) return error.WrongKind;
            panel = pi;
            switch (loc) {
                .art => |l| {
                    const pa = m.panels.items[pi].art.items[l.index];
                    // Made from a sketch or a tile: not the group's own.
                    if (pa.sketch_ink) return error.WrongKind;
                    try arts.append(sa, l.index);
                    area = area.join(pa.box());
                },
                .region => |l| {
                    const r = m.regionsIn(l.parent)[l.index];
                    const b = plainTrackBox(r, m.posOf(r)) orelse return error.WrongKind;
                    if (m.trackFlow(l.parent, l.index)) |f| if (f.trackCount() > 1) return error.BadJoin;
                    try takes.append(sa, l.index);
                    area = area.join(b);
                },
                .panel => unreachable,
            }
        }
        const pi = panel orelse return error.NoSuchItem;
        if (area.isEmpty()) return error.BadSize;
        const parent: Parent = .{ .panel = pi };
        const centre: geom.Point = .{ .x = (area.x0 + area.x1) / 2, .y = (area.y0 + area.y1) / 2 };
        const own = try al.alloc(PanelArt, arts.items.len);
        for (arts.items, own) |ai, *o| {
            const pa = m.panels.items[pi].art.items[ai];
            o.* = pa;
            o.id = .none;
            o.name = try al.dupe(u8, pa.name);
            o.shapes = try art_.dupeShapes(al, pa.shapes, .{ .x = 0, .y = 0 });
            o.prim = try art_.dupePrimitive(al, pa.prim);
            o.at = .{ .x = pa.at.x - centre.x, .y = pa.at.y - centre.y };
        }
        const got = try m.tracksOf(sa, parent, takes.items, area);
        const box: geom.Box = .{ .x0 = area.x0 - centre.x, .x1 = area.x1 - centre.x, .y0 = area.y0 - centre.y, .y1 = area.y1 - centre.y };
        var pnb: [64]u8 = undefined;
        const proto_name = try sa.dupe(u8, m.freshOrSame(&pnb, .prototypes, name, "Tile"));
        const pid = try m.addPrototype(proto_name, .{ .tracks = got.tracks, .on_panel = .{ .art = own, .box = box } });
        var buf: [48]u8 = undefined;
        var pb: [48]u8 = undefined;
        var made: Tile = .{ .designator = m.freeDesignator(designatorPrefix(&pb, proto_name), &buf), .prototype = pid };
        for (got.flows) |f| try made.flows.append(sa, f);
        const id = try m.addTile(made);
        // The members leave the panel (last first); the group, left
        // empty, goes with them.
        std.mem.sort(usize, takes.items, {}, std.sort.desc(usize));
        for (takes.items) |ri| try m.removeRegion(parent, ri);
        std.mem.sort(usize, arts.items, {}, std.sort.desc(usize));
        for (arts.items) |ai| m.removeArt(pi, ai);
        try m.panels.items[pi].tiles.append(al, .{ .tile = id, .at = centre });
        try m.syncSketchPanelInk(pi);
        m.revision += 1;
        return id;
    }

    /// Tracks `takes` of `parent` as a prototype's tracks, their face
    /// `area` (insets from it), with their text as a tile's flows.
    fn tracksOf(m: *Model, sa: Allocator, parent: Parent, takes: []const usize, area: geom.Box) Error!struct { tracks: []const TileTrack, flows: []const TileFlow } {
        var tracks: std.ArrayList(TileTrack) = .empty;
        var flows: std.ArrayList(TileFlow) = .empty;
        for (takes) |ri| {
            const r = m.regionsIn(parent)[ri];
            const b = plainTrackBox(r, m.posOf(r)) orelse continue;
            var tb: [64]u8 = undefined;
            var tname: []const u8 = m.nameOf(r);
            var k: u32 = 2;
            while (for (tracks.items) |tt| {
                if (std.mem.eql(u8, tt.name, tname)) break true;
            } else false) : (k += 1) tname = std.fmt.bufPrint(&tb, "{s}{d}", .{ m.nameOf(r), k }) catch m.nameOf(r);
            const tid = m.newId();
            try tracks.append(sa, .{
                .id = tid,
                .name = try sa.dupe(u8, tname),
                .place = .{ .inset = .{ .left = b.x0 - area.x0, .right = area.x1 - b.x1, .bottom = b.y0 - area.y0, .top = area.y1 - b.y1 } },
                .style = r.style orelse .none,
                .alignment = r.alignment,
            });
            var fl: TileFlow = .{ .track = tid };
            for (m.flowItems(parent, ri)) |it| try fl.items.append(sa, it);
            try flows.append(sa, fl);
        }
        return .{ .tracks = tracks.items, .flows = flows.items };
    }

    /// Explode a panel tile (the owner, 2026-12-09: an instance unlinked
    /// is a group again): its drawing as it is drawn now becomes line art
    /// of the panel's own (holes as cutouts, ink), its tracks with their
    /// text the panel's tracks, all where they were, grouped; the tile
    /// goes. Its prototype stays. Returns the group.
    pub fn explodePanelTile(m: *Model, id: TileId) Error!ObjectId {
        const where = m.panelTileOf(id) orelse return error.NoSuchTile;
        const pi = where.panel;
        const parent: Parent = .{ .panel = pi };
        const at = m.panels.items[pi].tiles.items[where.index].at;
        const pt_proto = m.prototypeOf(id);
        const op = pt_proto.on_panel orelse return error.WrongKind;
        var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
        defer scratch.deinit();
        const sa = scratch.allocator();
        var members: std.ArrayList(ObjectId) = .empty;
        // Its art as drawn, its own now.
        var copies: std.ArrayList(PanelArt) = .empty;
        for (m.panels.items[pi].art.items) |pa| if (pa.tile == id) {
            var c = pa;
            c.tile = .none;
            c.sketch_ink = false;
            c.figure = .none;
            try copies.append(sa, c);
        };
        for (copies.items) |c| {
            const ai = try m.addArt(pi, c);
            try members.append(sa, m.panels.items[pi].art.items[ai].id);
        }
        // Its tracks, with its text in them.
        const face: geom.Box = .{ .x0 = at.x + op.box.x0, .x1 = at.x + op.box.x1, .y0 = at.y + op.box.y0, .y1 = at.y + op.box.y1 };
        for (pt_proto.tracks) |tt| {
            if (tt.cell != null) continue;
            const f = m.tileFlow(id, tt.id) orelse continue;
            if (f.items.items.len == 0) continue;
            const items = try sa.dupe(Item, f.items.items);
            const b = tt.place.inset.inset(face);
            if (!(b.width() > 0 and b.height() > 0)) continue;
            const o = TileRegion.oriented(.row);
            const ri = try m.addRegion(parent, tt.name, .{ .w = 1, .h = 1, .pitch = b.height(), .direction = o.direction, .rotation = o.rotation, .stack = o.stack, .style = if (tt.style == .none) null else tt.style, .alignment = tt.alignment }, .{ .x = b.x0, .y = b.y1 });
            m.regionsIn(parent)[ri].w = b.width() / b.height();
            for (items) |it| try m.place(parent, ri, null, it);
            try members.append(sa, m.regionsIn(parent)[ri].id);
        }
        m.removeTile(id);
        if (members.items.len == 0) return error.NoSuchItem;
        var nb: [64]u8 = undefined;
        const space_id = m.panels.items[pi].space;
        const gname = try sa.dupe(u8, m.freshName(&nb, .{ .space = space_id }, m.nameOf(pt_proto)));
        return m.makeGroup(members.items, gname);
    }

    fn hasGeom(list: []const u32, g: u32) bool {
        return std.mem.indexOfScalar(u32, list, g) != null;
    }

    /// Removes from `sk` the objects and lone curves of `chosen` (when
    /// `taken`), or all but them.
    fn dropUnchosen(sk: *sketch_.Sketch, al: Allocator, chosen: []const u32, objects: []const sketch_.GroupId, taken: bool) Error!void {
        var gone: std.ArrayList(sketch_.GroupId) = .empty;
        for (sk.geometry.items, 0..) |g, gi| {
            if (g.removed or g.reference) continue;
            const in = hasGeom(chosen, @intCast(gi));
            if (in != taken) continue;
            if (sketch_.composite.objectOf(sk, @intCast(gi))) |obj| {
                if (std.mem.indexOfScalar(sketch_.GroupId, gone.items, obj) != null) continue;
                // An object goes whole: taken whole, or not at all.
                if (taken and std.mem.indexOfScalar(sketch_.GroupId, objects, obj) == null) continue;
                try gone.append(al, obj);
                sketch_.composite.removeObject(sk, al, obj) catch {};
                continue;
            }
            sk.removeGeometry(@intCast(gi)) catch {};
        }
    }

    /// Removes tile `id`: it leaves every track it is in, which reflows.
    pub fn removeTile(m: *Model, id: TileId) void {
        // A build sheet's piece: its row makes one fewer.
        if (m.tileConst(id).made) |made| if (!m.tileConst(id).removed) m.lowerQuantity(made) catch {};
        m.tile(id).made = null;
        m.unplace(id);
        for (m.panels.items) |*p| for (p.grids.items) |*g| {
            var ii: usize = 0;
            while (ii < g.instances.items.len) {
                if (g.instances.items[ii].tile == id) _ = g.instances.orderedRemove(ii) else ii += 1;
            }
        };
        // A panel tile: off its panel, its drawing with it.
        if (m.panelTileOf(id)) |at| {
            _ = m.panels.items[at.panel].tiles.orderedRemove(at.index);
            m.syncSketchPanelInk(at.panel) catch {};
        }
        m.tile(id).removed = true;
        m.revision += 1;
    }

    pub fn addPrototype(m: *Model, name: []const u8, p: TilePrototype) Error!PrototypeId {
        var copy = try m.dupePrototype(p);
        copy.id = m.newId();
        try m.prototypes.append(m.a(), copy);
        try m.nameItem(&m.prototypes.items[m.prototypes.items.len - 1], name);
        m.revision += 1;
        return copy.id;
    }

    /// Changes a prototype, and with it every tile made from it.
    pub fn setPrototype(m: *Model, id: PrototypeId, p: TilePrototype) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        var copy = try m.dupePrototype(p);
        copy.id = id;
        m.proto(id).* = copy;
        m.revision += 1;
    }

    /// Changes how layer `i` of a prototype's art is painted. Its outline is
    /// left as drawn.
    pub fn setLayerPaint(m: *Model, id: PrototypeId, i: usize, paint: art_.Paint) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const p = m.proto(id);
        const art = p.art orelse return error.NoSuchLayer;
        if (i >= art.layers.len) return error.NoSuchLayer;
        const layers = try m.a().dupe(art_.Layer, art.layers);
        layers[i].paint = paint;
        p.art.?.layers = layers;
        m.revision += 1;
    }

    /// How many tiles are made from prototype `id`.
    pub fn prototypeUses(m: *const Model, id: PrototypeId) usize {
        var n: usize = 0;
        for (m.tiles.items) |t| {
            if (!t.removed and t.prototype == id) n += 1;
        }
        // A grid's stamp uses it whether or not it has instances yet.
        for (0..m.parentCount()) |pk| for (m.gridsIn(m.parentAt(pk))) |g| for (g.stamps.items) |st| {
            if (st.prototype == id) n += 1;
        };
        return n;
    }

    /// A copy of prototype `id` named `name`, art and all; returns its id.
    pub fn duplicatePrototype(m: *Model, id: PrototypeId, name: []const u8) Error!PrototypeId {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const copy = m.proto(id).*;
        // Its tracks are its own: new IDs.
        const tracks = try m.a().dupe(TileTrack, copy.tracks);
        for (tracks) |*tt| tt.id = .none;
        var c = copy;
        c.tracks = tracks;
        return m.addPrototype(name, c);
    }

    /// Removes prototype `id`, which no tile or stamp may still use.
    /// Tracks made for it no longer name a prototype.
    pub fn removePrototype(m: *Model, id: PrototypeId) Error!void {
        const i = m.protoIndex(id) orelse return error.NoSuchPrototype;
        if (m.prototypeUses(id) > 0) return error.PrototypeInUse;
        _ = m.prototypes.orderedRemove(i);
        for (m.panels.items) |*panel| for (panel.regions.items) |*r| if (r.prototype) |rp| {
            if (rp == id) r.prototype = null;
        };
        if (m.blank_prototype) |b| if (b == id) {
            m.blank_prototype = null;
        };
        m.revision += 1;
    }

    /// Sets or clears a prototype's art; null draws it plain from its insets.
    /// Gives prototype `id` its own copy of sketch `index` of space `space`,
    /// which must be fully constrained: its tiles are then drawn from it,
    /// solved for each tile's size with parameter `width_param` set to the
    /// tile's width and `height_param` to its height (mm), the sketch's
    /// origin `offset` from the tile's origin. Refused for a sketch that is
    /// not fully constrained or lacks the parameters.
    pub fn applySketch(m: *Model, id: PrototypeId, index: usize, width_param: []const u8, height_param: []const u8, offset: geom.Point) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const src = try m.sketchAt(index);
        var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
        defer scratch.deinit();
        var copy = try src.sketch.clone(m.a());
        _ = try copy.solve(m.arena.child_allocator);
        const an = try copy.analyse(m.arena.child_allocator, scratch.allocator());
        if (!an.fully_constrained) return error.NotFullyConstrained;
        for ([_][]const u8{ width_param, height_param }) |name| {
            if (name.len == 0) continue; // no size parameter: one size
            const found = for (copy.params.items) |p| {
                if (std.mem.eql(u8, p.name, name)) break true;
            } else false;
            if (!found) return error.NoSuchParameter;
        }
        m.proto(id).sketch = .{
            .id = m.newId(),
            .from = src.id,
            .sketch = copy,
            .width_param = try m.a().dupe(u8, width_param),
            .height_param = try m.a().dupe(u8, height_param),
            .offset = offset,
            // Applied again: still placed from where it was.
            .centred = if (m.proto(id).sketch) |old| old.centred else false,
            .version = src.version,
        };
        m.revision += 1;
    }

    /// A picture slot on prototype `id` (plan 2, the owner 2026-12-05:
    /// pictures placed by frames in the prototype's sketch): a picture
    /// named `name`, its window the piece less `inset` (mm), held to the
    /// piece's outline so it follows each piece's size, showing `image`
    /// fitted as `fit` says. A prototype with no sketch is given one
    /// first ("<name> face", in a space of its own): its outline the piece
    /// less its body inset, from parameters `w` and `h`. In a sketch of its
    /// own, the picture is held to its first rectangle.
    pub fn addPictureSlot(m: *Model, id: PrototypeId, name: []const u8, image: ObjectId, inset: Sides, fit: sketch_.library.Fit) Error!void {
        const lib = sketch_.library;
        const face = try m.prototypeFace(id);
        const al = m.a();
        const it = m.sketches.items[face.si];
        const sk = &it.sketch;
        const ii = m.imageFileIndex(image);
        const aspect: f64 = if (ii) |k| @as(f64, @floatFromInt(@max(m.image_files.items[k].px_w, 1))) / @as(f64, @floatFromInt(@max(m.image_files.items[k].px_h, 1))) else 1;
        // The window as the piece less `inset`, held to the outline's corners.
        const win: geom.Box = .{ .x0 = inset.left, .y0 = inset.bottom, .x1 = face.size.x - inset.right, .y1 = face.size.y - inset.top };
        const obj = lib.addPicture(sk, al, win, aspect, fit) catch |err| return libraryError(err);
        try sk.picture_links.append(al, .{ .group = obj, .name = try al.dupe(u8, name), .image = @intFromEnum(image) });
        const p0 = lib.pictureFirst(sk, obj).?;
        _ = try sk.addConstraint(al, .{ .kind = .{ .parallel = .{ .a = p0 + lib.Picture.window_bottom, .b = face.outline } } });
        try m.holdToOutline(sk, face.outline, p0 + lib.Picture.window_bottom, win);
        try m.prototypeFaceDone(id, face);
    }

    /// An area of colour on prototype `id`'s face (plan 3, the owner
    /// 2026-12-05): a rectangle, the piece less `inset` (mm), held to the
    /// face's outline, filled in a fill style taking colour slot `slot`'s
    /// colour on each piece (the slot added, black, if the prototype has
    /// none of that name).
    pub fn addColourArea(m: *Model, id: PrototypeId, slot: []const u8, inset: Sides) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        if (std.mem.trim(u8, slot, " ").len == 0) return error.BadName;
        const lib = sketch_.library;
        var default: art_.Color = .{ .r = 0, .g = 0, .b = 0 };
        const has = for (m.proto(id).colours) |sl| {
            if (std.mem.eql(u8, sl.name, slot)) {
                default = sl.color;
                break true;
            }
        } else false;
        if (!has) {
            const list = try m.a().alloc(ColourSlot, m.proto(id).colours.len + 1);
            @memcpy(list[0 .. list.len - 1], m.proto(id).colours);
            list[list.len - 1] = .{ .name = try m.a().dupe(u8, slot), .color = default };
            m.proto(id).colours = list;
        }
        const face = try m.prototypeFace(id);
        const al = m.a();
        const sk = &m.sketches.items[face.si].sketch;
        const box: geom.Box = .{ .x0 = inset.left, .y0 = inset.bottom, .x1 = face.size.x - inset.right, .y1 = face.size.y - inset.top };
        const obj = lib.addRect(sk, al, .corners, box, false) catch |err| return libraryError(err);
        const r0 = (sk.groups.get(obj) catch return error.NoSuchItem).geometry.items[0];
        try m.holdToOutline(sk, face.outline, r0, box);
        // Its fill: a style of the slot's colour.
        var nb: [96]u8 = undefined;
        const style_name = std.fmt.bufPrint(&nb, "{s} (colour slot)", .{slot}) catch slot;
        const style = for (m.fill_styles.items) |st| {
            if (std.mem.eql(u8, st.slot, slot)) break st.id;
        } else blk: {
            const sid = try m.addFillStyle(style_name, .{ .color = default, .pattern = .solid });
            const k = m.fillStyleIndex(sid).?;
            m.fill_styles.items[k].slot = try al.dupe(u8, slot);
            break :blk sid;
        };
        if (m.sketchFigure(m.sketches.items[face.si].id) == null) _ = try m.addDrawing(face.si, "Face");
        const was = m.current_fill;
        m.current_fill = style;
        defer m.current_fill = was;
        const sides = [4]u32{ r0, r0 + 1, r0 + 2, r0 + 3 };
        try m.setFill(face.si, &sides, false, true);
        try m.prototypeFaceDone(id, face);
        try m.syncSheets();
    }

    const Face = struct { si: usize, outline: sketch_.GeomId, size: geom.Point, made: bool };

    /// Prototype `id`'s face sketch, made if it has none ("<name> face",
    /// in a space of its own: its outline the piece less its body inset,
    /// from parameters `w` and `h`), solved; its outline is its first
    /// rectangle.
    fn prototypeFace(m: *Model, id: PrototypeId) Error!Face {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const lib = sketch_.library;
        const gpa = m.arena.child_allocator;
        const al = m.a();
        const pr = m.proto(id);
        const pw = (pr.unit orelse 19.05) * pr.smallest(.row, .along);
        const ph = (pr.unit orelse 19.05) * pr.smallest(.row, .across);
        var nb: [128]u8 = undefined;
        const made = pr.sketch == null;
        const si = if (pr.sketch) |ps| m.sketchIndex(ps.from) orelse return error.NoSuchItem else blk: {
            const b = pr.body_inset;
            const si = try m.addSketchSpace(std.fmt.bufPrint(&nb, "{s} face", .{m.nameOf(pr)}) catch "Face");
            const sk = &m.sketches.items[si].sketch;
            var vb: [32]u8 = undefined;
            try sk.setParam(al, "w", std.fmt.bufPrint(&vb, "{d}", .{pw}) catch "1");
            try sk.setParam(al, "h", std.fmt.bufPrint(&vb, "{d}", .{ph}) catch "1");
            const obj = lib.addRect(sk, al, .corners, .{ .x0 = b.left, .y0 = b.bottom, .x1 = pw - b.right, .y1 = ph - b.top }, false) catch |err| return libraryError(err);
            const r0 = (sk.groups.get(obj) catch return error.NoSuchItem).geometry.items[0];
            _ = try sk.addConstraint(al, .{ .kind = .{ .fixed = .{ .p = .{ .geom = r0, .role = .start }, .at = .{ .x = b.left, .y = b.bottom } } } });
            const dw = try sk.addConstraint(al, .{ .kind = .{ .distance_x = .{ .a = .{ .geom = r0, .role = .start }, .b = .{ .geom = r0, .role = .end }, .value = pw - b.left - b.right } } });
            const dh = try sk.addConstraint(al, .{ .kind = .{ .distance_y = .{ .a = .{ .geom = r0 + 1, .role = .start }, .b = .{ .geom = r0 + 1, .role = .end }, .value = ph - b.top - b.bottom } } });
            var eb: [64]u8 = undefined;
            try sk.setExpr(al, dw, std.fmt.bufPrint(&eb, "w - {d}", .{b.left + b.right}) catch "w");
            try sk.setExpr(al, dh, std.fmt.bufPrint(&eb, "h - {d}", .{b.top + b.bottom}) catch "h");
            break :blk si;
        };
        const it = m.sketches.items[si];
        if (it.accepted != null) return error.NoRoom; // a draft pending: finish it first
        const sk = &it.sketch;
        const outline = for (sk.groups.list.items, 0..) |g, gi| {
            if (!g.removed and g.kind == .library and std.mem.eql(u8, g.type_name, lib.rect_type)) break @as(sketch_.GroupId, @intCast(gi));
        } else return error.NoSuchItem;
        _ = try sk.solve(gpa);
        const o0 = (sk.groups.get(outline) catch return error.NoSuchItem).geometry.items[0];
        return .{ .si = si, .outline = o0, .size = .{ .x = pw, .y = ph }, .made = made };
    }

    /// A rectangle's (sides from `r0`, as `library.Rect`) corners held to
    /// the outline's (sides from `o0`) where `box` puts them now.
    fn holdToOutline(m: *Model, sk: *sketch_.Sketch, o0: sketch_.GeomId, r0: sketch_.GeomId, box: geom.Box) Error!void {
        const al = m.a();
        const obl = try sk.point(.{ .geom = o0, .role = .start });
        const otr = try sk.point(.{ .geom = o0 + 2, .role = .start });
        const rt = r0 + 2;
        _ = try sk.addConstraint(al, .{ .kind = .{ .distance_x = .{ .a = .{ .geom = o0, .role = .start }, .b = .{ .geom = r0, .role = .start }, .value = box.x0 - obl.x } } });
        _ = try sk.addConstraint(al, .{ .kind = .{ .distance_y = .{ .a = .{ .geom = o0, .role = .start }, .b = .{ .geom = r0, .role = .start }, .value = box.y0 - obl.y } } });
        _ = try sk.addConstraint(al, .{ .kind = .{ .distance_x = .{ .a = .{ .geom = rt, .role = .start }, .b = .{ .geom = o0 + 2, .role = .start }, .value = otr.x - box.x1 } } });
        _ = try sk.addConstraint(al, .{ .kind = .{ .distance_y = .{ .a = .{ .geom = rt, .role = .start }, .b = .{ .geom = o0 + 2, .role = .start }, .value = otr.y - box.y1 } } });
    }

    /// A face sketch edited: solved, and its prototype's copy taken again.
    fn prototypeFaceDone(m: *Model, id: PrototypeId, face: Face) Error!void {
        const it = m.sketches.items[face.si];
        _ = try it.sketch.solve(m.arena.child_allocator);
        it.version += 1;
        if (face.made) {
            try m.applySketch(id, face.si, "w", "h", .{ .x = 0, .y = 0 });
        } else try m.syncPrototypeSketches();
        try m.syncSketchFigures(it.id);
        m.revision += 1;
    }

    /// Prototypes' sketches follow their sources (the owner, 2026-12-02: a
    /// live link, as a stamp's is): when a source sketch has changed since
    /// its copy was taken, the copy is taken again from the sketch as last
    /// accepted. A source that no longer fits (not fully constrained, or a
    /// size parameter gone) leaves the copy as it was.
    pub fn syncPrototypeSketches(m: *Model) Error!void {
        for (m.prototypes.items) |*pr| {
            const ps = &(pr.sketch orelse continue);
            if (ps.from == .none) continue;
            const ski = m.sketchIndex(ps.from) orelse continue;
            const it = m.sketches.items[ski];
            if (it.version == ps.version) continue;
            ps.version = it.version;
            var scratch: std.heap.ArenaAllocator = .init(m.arena.child_allocator);
            defer scratch.deinit();
            var copy = try it.usedConst().clone(m.a());
            _ = copy.solve(m.arena.child_allocator) catch continue;
            const an = copy.analyse(m.arena.child_allocator, scratch.allocator()) catch continue;
            if (!an.fully_constrained) continue;
            const fits = for ([_][]const u8{ ps.width_param, ps.height_param }) |name| {
                if (name.len == 0) continue;
                const found = for (copy.params.items) |p| {
                    if (std.mem.eql(u8, p.name, name)) break true;
                } else false;
                if (!found) break false;
            } else true;
            if (!fits) continue;
            ps.sketch = copy;
            m.revision += 1;
        }
    }

    /// Moves the sketch of prototype `id` on its tiles.
    pub fn setPrototypeSketchOffset(m: *Model, id: PrototypeId, offset: geom.Point) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const ps = &(m.proto(id).sketch orelse return error.NoSuchItem);
        ps.offset = offset;
        m.revision += 1;
    }

    /// Places prototype `id`'s sketch from its tiles' centres (or their
    /// bottom-left corners).
    pub fn setPrototypeSketchCentred(m: *Model, id: PrototypeId, centred: bool) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        const ps = &(m.proto(id).sketch orelse return error.NoSuchItem);
        ps.centred = centred;
        m.revision += 1;
    }

    /// Takes prototype `id`'s sketch away: its tiles are drawn as before.
    pub fn removePrototypeSketch(m: *Model, id: PrototypeId) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        m.proto(id).sketch = null;
        m.revision += 1;
    }

    /// Sets tile `id`'s own value for its prototype's sketch parameter
    /// `name`; null takes it away, so the sketch's own expression holds.
    pub fn setTileParam(m: *Model, id: TileId, name: []const u8, value: ?f64) Error!void {
        const t = m.tile(id);
        for (t.params.items, 0..) |p, i| if (std.mem.eql(u8, p.name, name)) {
            if (value) |v| t.params.items[i].value = v else _ = t.params.orderedRemove(i);
            m.revision += 1;
            return;
        };
        if (value) |v| try t.params.append(m.a(), .{ .name = try m.a().dupe(u8, name), .value = v });
        m.revision += 1;
    }

    pub fn setPrototypeArt(m: *Model, id: PrototypeId, art: ?art_.Art) Error!void {
        if (m.protoIndex(id) == null) return error.NoSuchPrototype;
        m.proto(id).art = if (art) |x| try art_.dupe(m.a(), x) else null;
        m.revision += 1;
    }

    fn dupePrototype(m: *Model, p: TilePrototype) Allocator.Error!TilePrototype {
        var copy = p;
        // A copy of its sketch, with an ID of its own.
        if (p.sketch) |ps| copy.sketch = .{
            .id = m.newId(),
            .from = ps.from,
            .sketch = try ps.sketch.clone(m.a()),
            .width_param = try m.a().dupe(u8, ps.width_param),
            .height_param = try m.a().dupe(u8, ps.height_param),
            .offset = ps.offset,
        };
        const tracks = try m.a().alloc(TileTrack, p.tracks.len);
        for (p.tracks, tracks) |tt, *out| {
            out.* = tt;
            out.name = try m.a().dupe(u8, tt.name);
            if (out.id == .none) out.id = m.newId();
        }
        copy.tracks = tracks;
        if (p.art) |art| copy.art = try art_.dupe(m.a(), art);
        copy.widths = try m.a().dupe(f64, p.widths);
        copy.heights = try m.a().dupe(f64, p.heights);
        const solids = try m.a().dupe(TileSolid, p.solids);
        for (solids) |*so| so.slots = try m.a().dupe(PlaneSlot, so.slots);
        copy.solids = solids;
        return copy;
    }

    /// Resizes tile `id`, u. A size its prototype does not allow is kept and
    /// flagged when placed.
    pub fn setTileSize(m: *Model, id: TileId, w: f64, h: f64) Error!void {
        if (!(w > 0 and h > 0)) return error.BadSize;
        const t = m.tile(id);
        t.w = w;
        t.h = h;
        m.revision += 1;
    }

    /// Makes tile `id` an instance of another prototype.
    pub fn setTilePrototype(m: *Model, id: TileId, prototype: PrototypeId) Error!void {
        if (m.protoIndex(prototype) == null) return error.NoSuchPrototype;
        m.tile(id).prototype = prototype;
        m.revision += 1;
    }

    /// Adds a tile with a designator unique among the model's tiles. A tile
    /// added before any prototype gets a plain one, with no insets.
    pub fn addTile(m: *Model, t: Tile) Error!TileId {
        if (!(t.w > 0 and t.h > 0)) return error.BadSize;
        if (m.findTile(t.designator) != null) return error.DuplicateDesignator;
        if (m.prototypes.items.len == 0 and t.prototype == .none) _ = try m.addPrototype("Plain", .{});
        var copy = t;
        if (copy.prototype == .none) copy.prototype = m.prototypes.items[0].id;
        if (m.protoIndex(copy.prototype) == null) return error.NoSuchPrototype;
        copy.designator = try m.a().dupe(u8, t.designator);
        // Its own copy of what is in its tracks.
        copy.flows = .empty;
        for (t.flows.items) |f| {
            var c: TileFlow = .{ .track = f.track };
            for (f.items.items) |it| {
                var ci = it;
                if (ci.what == .run) ci.what.run.content = try m.a().dupe(u8, it.what.run.content);
                try c.items.append(m.a(), ci);
            }
            try copy.flows.append(m.a(), c);
        }
        copy.id = m.newId();
        try m.tiles.append(m.a(), copy);
        m.revision += 1;
        return copy.id;
    }

    /// Takes `id` out of every track it is in, keeping the tile itself.
    pub fn unplace(m: *Model, id: TileId) void {
        for (m.flows.items) |f| {
            var i: usize = 0;
            while (i < f.items.items.len) {
                const here = f.items.items[i].tileOf();
                if (here != null and here.? == id) _ = f.items.orderedRemove(i) else i += 1;
            }
        }
        m.revision += 1;
    }

    pub fn findTile(m: *const Model, designator: []const u8) ?TileId {
        for (m.tiles.items) |t| {
            if (!t.removed and std.mem.eql(u8, t.designator, designator)) return t.id;
        }
        return null;
    }
};

test "panels may hang off the sheet, flagged, but keep a grip on it; a smaller sheet does not move them" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    // A2 landscape is 594 wide: a 700 mm panel hangs off, but is placed.
    const big = try m.placePanel("big", .{ .w = 700, .h = 100 }, .{ .x = 0, .y = 0 });
    try std.testing.expect(!m.compliant(big));
    try std.testing.expectError(error.OffSheet, m.placePanel("away", .{ .w = 50, .h = 50 }, .{ .x = 600, .y = 10 }));
    const p = try m.placePanel("P", .{ .w = 150, .h = 100 }, .{ .x = 400, .y = 10 });
    // Past the right edge: allowed, and flagged.
    try m.movePanel(p, .{ .x = 500, .y = 10 });
    try std.testing.expect(!m.compliant(p));
    // But not off it: 5 mm must stay on.
    try std.testing.expectError(error.OffSheet, m.movePanel(p, .{ .x = 590, .y = 10 }));
    try std.testing.expectEqual(589, m.clampOnSheet(p, .{ .x = 700, .y = 10 }).x);
    try std.testing.expectEqual(-145, m.clampOnSheet(p, .{ .x = -400, .y = 10 }).x);
    try m.setSheet(.standard(1, .portrait)); // A3 portrait: 297 wide
    try std.testing.expectEqual(500, m.posOf(m.panels.items[p]).x);
    // Left entirely off by the smaller sheet, it can be brought back.
    try m.movePanel(p, .{ .x = 100, .y = 10 });
    // Ink area 105..245 inside the sheet's 20..287: compliant.
    try std.testing.expect(m.compliant(p));
    // Its outline may reach into the sheet's margins, its ink area may not.
    try std.testing.expect(m.compliantAt(p, .{ .x = 15, .y = 10 }));
    try std.testing.expect(!m.compliantAt(p, .{ .x = 14, .y = 10 }));
}

test "removing a panel removes its tiles and frees their designators" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.placePanel("A", .{ .w = 50, .h = 50 }, .{ .x = 0, .y = 0 });
    const b = try m.placePanel("B", .{ .w = 50, .h = 50 }, .{ .x = 100, .y = 0 });
    const r = try m.addRegion(.{ .panel = b }, "row", .{ .w = 2, .h = 1, .pitch = 19.05 }, .{ .x = 0, .y = 50 });
    try m.place(.{ .panel = b }, r, null, .{ .what = .{ .tile = try m.addTile(.{ .designator = "K1" }) } });
    m.removePanel(0);
    try std.testing.expectEqualStrings("B", m.nameOf(m.panels.items[0]));
    m.removePanel(0);
    try std.testing.expectEqual(0, m.panels.items.len);
    try std.testing.expect(m.findTile("K1") == null);
    _ = try m.addTile(.{ .designator = "K1" });
}

test "ruler coordinates count from the chosen corner" {
    var s: Sheet = .{};
    const p: geom.Point = .{ .x = 100, .y = 50 };
    try std.testing.expectEqual(p, s.toRuler(p));
    s.ruler_origin = .top_right;
    const r = s.toRuler(p);
    try std.testing.expectEqual(494, r.x);
    try std.testing.expectEqual(370, r.y);
    try std.testing.expectEqual(p, s.fromRuler(r));
}

test "standard sheets turn with their orientation" {
    const a3 = Sheet.standard(1, .landscape);
    try std.testing.expectEqual(420, a3.w);
    try std.testing.expectEqual(297, a3.h);
    const letter = Sheet.standard(5, .portrait);
    try std.testing.expectEqual(215.9, letter.w);
    const default: Sheet = .{};
    try std.testing.expectEqual(Sheet.standard(2, .landscape).w, default.w);
}

test "designators are unique and actions bump the revision" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("board", 100, 50);
    const r = try m.addRegion(.{ .panel = p }, "main", .{ .w = 5, .h = 2, .pitch = 19.05 }, .{ .x = 0, .y = 50 });
    const key = try m.addPrototype("key", .{ .tracks = &.{.{ .name = "top" }} });
    const q = try m.addTile(.{ .designator = "Q", .prototype = key });
    try std.testing.expectError(error.DuplicateDesignator, m.addTile(.{ .designator = "Q" }));
    try std.testing.expectError(error.NoSuchPrototype, m.addTile(.{ .designator = "R", .prototype = @fromBackingInt(@intCast(9999)) }));
    try m.place(.{ .panel = p }, r, null, .{ .what = .{ .tile = q } });
    const before = m.revision;
    try m.setTrackText(q, "top", "q");
    try std.testing.expect(m.revision > before);
    try std.testing.expectEqualStrings("q", m.tileFlow(q, m.tileTrackNamed(q, "top").?).?.items.items[0].what.run.content);
    try std.testing.expectError(error.NoSuchTrack, m.setTrackText(q, "front", "x"));
}

test "a prototype's sizing rules: which ways a tile grows, and to what" {
    const key: TilePrototype = .{ .widths = &.{ 1, 1.25, 2.25 }, .heights = &.{ 1, 2 } };
    try std.testing.expect(key.allows(1, 1));
    try std.testing.expect(key.allows(2.25, 2));
    try std.testing.expect(!key.allows(1.3, 1));
    try std.testing.expect(!key.allows(1, 3));
    // Growing only wider: any width, but one track high.
    const bar: TilePrototype = .{ .expand = .{ .vertical = false } };
    try std.testing.expect(bar.allows(6.25, 1));
    try std.testing.expect(!bar.allows(1, 2));
    // Not growing at all: 1u × 1u only.
    const button: TilePrototype = .{ .expand = .{ .horizontal = false, .vertical = false } };
    try std.testing.expect(button.allows(1, 1));
    try std.testing.expect(!button.allows(1.25, 1));
}

test "a layer's paint changes; its outline does not" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const look = try art_.keycap(arena.allocator(), .{
        .pitch = 19.05,
        .body_inset = .all(0.5),
        .face_inset = .all(3),
        .body = .{ .solid = .hex("#ffffff") },
        .edge = null,
        .face = .{ .solid = .hex("#eeeeee") },
    });
    const key = try m.addPrototype("key", .{ .art = look });
    const before = m.proto(key).art.?.layers[0].outline.wires.ptr;
    try m.setLayerPaint(key, 0, .{ .fill = .{ .solid = .hex("#202020") }, .edge = .hex("#000000") });
    const layer = m.proto(key).art.?.layers[0];
    try std.testing.expectEqual(art_.Color.hex("#202020"), layer.paint.fill.solid);
    try std.testing.expectEqual(before, layer.outline.wires.ptr);
    try std.testing.expectError(error.NoSuchLayer, m.setLayerPaint(key, 5, .{}));
    const plain = try m.addPrototype("plain", .{});
    try std.testing.expectError(error.NoSuchLayer, m.setLayerPaint(plain, 0, .{}));
}

test "prototypes are duplicated with tracks of their own; a renamed track keeps each tile's text; prototypes are removed when unused" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const key = try m.addPrototype("key", .{ .face_inset = .all(2), .tracks = &.{ .{ .name = "top" }, .{ .name = "front" } } });
    const k = try m.addTile(.{ .designator = "K1", .prototype = key });
    try m.setTrackText(k, "top", "A");
    const top = m.tileTrackNamed(k, "top").?;

    // A copy is independent of its original, its tracks its own.
    const wide = try m.duplicatePrototype(key, "wide key");
    try std.testing.expectEqualStrings("wide key", m.nameOf(m.proto(wide)));
    try std.testing.expectEqual(2, m.proto(wide).tracks.len);
    try std.testing.expect(m.proto(wide).tracks[0].id != top);
    _ = try m.addPrototypeTrack(wide, .{ .name = "side" });
    try std.testing.expectEqual(2, m.proto(key).tracks.len);
    try std.testing.expectError(error.DuplicateTrack, m.addPrototypeTrack(wide, .{ .name = "side" }));

    // A renamed track keeps each tile's text: it is matched by ID.
    var renamed = m.proto(key).tracks[0];
    renamed.name = "legend";
    try m.setPrototypeTrack(key, top, renamed);
    try std.testing.expectEqual(top, m.tileTrackNamed(k, "legend").?);
    try std.testing.expectEqualStrings("A", m.tileFlow(k, top).?.items.items[0].what.run.content);

    // A removed track hides the tile's text, which stays.
    try m.removePrototypeTrack(key, top);
    try std.testing.expectEqual(1, m.proto(key).tracks.len);
    try std.testing.expect(m.tileFlow(k, top) != null);

    // Only an unused prototype goes; tiles of others keep theirs.
    const spare = try m.addPrototype("spare", .{});
    try m.setTilePrototype(k, spare);
    try std.testing.expectError(error.PrototypeInUse, m.removePrototype(spare));
    try m.removePrototype(key);
    try std.testing.expectEqual(spare, m.tileConst(k).prototype);
    try std.testing.expectEqualStrings("spare", m.nameOf(m.prototypeOf(k)));
}

test "a prototype's smallest size and size step follow which way its tracks run" {
    const key: TilePrototype = .{ .widths = &.{ 1, 1.25, 1.5, 2.25, 6.25 }, .heights = &.{ 1, 2 } };
    try std.testing.expectEqual(1, key.smallest(.row, .along));
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), key.step(.row, .along), 1e-9);
    try std.testing.expectEqual(1, key.step(.row, .across));
    // Columns run the other way: heights along, widths across.
    try std.testing.expectEqual(1, key.step(.column, .along));
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), key.step(.column, .across), 1e-9);
    const bar: TilePrototype = .{ .widths = &.{ 2, 3 }, .expand = .{ .vertical = false } };
    try std.testing.expectEqual(2, bar.smallest(.row, .along));
    try std.testing.expectEqual(1, bar.step(.row, .along));
    try std.testing.expectEqual(1, bar.step(.row, .across));
}

test "tracks are added empty; a removed tile leaves them" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("board", 200, 100);
    const key = try m.addPrototype("key", .{ .widths = &.{ 1, 1.5 }, .tracks = &.{.{ .name = "top" }} });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "keys", .origin = .{ .x = 5, .y = 95 }, .prototype = key, .count = 2, .length = 4.5, .pitch = 19.05 });
    const region = m.panels.items[p].regions.items[r];
    try std.testing.expectEqual(4.5, region.w);
    try std.testing.expectEqual(2, region.h);
    // No segments stored: they come as the flow needs them, along a path
    // that is straight until it is given control points.
    try std.testing.expectEqual(0, region.path.items.len);
    try std.testing.expectEqual(0, m.flowItems(.{ .panel = p }, r).len);
    try std.testing.expectEqual(0, m.tiles.items.len);

    // Columns: as thick as the smallest width, as long as asked.
    const c = try m.addTracks(.{ .panel = p }, .{ .name = "side", .origin = .{ .x = 120, .y = 95 }, .major = .column, .prototype = key, .count = 3, .length = 2, .pitch = 19.05 });
    const side = m.panels.items[p].regions.items[c];
    try std.testing.expectEqual(3, side.w);
    try std.testing.expectEqual(2, side.h);
    try std.testing.expectError(error.BadSize, m.addTracks(.{ .panel = p }, .{ .name = "x", .origin = .{ .x = 0, .y = 0 }, .prototype = key, .count = 1, .length = 0.5, .pitch = 19.05 }));

    for (0..4) |i| _ = try m.insertTile(.{ .panel = p }, r, i, key, 1);
    const t1 = m.findTile("T1").?;
    m.removeTile(t1);
    try std.testing.expectEqual(null, m.findTile("T1"));
    try std.testing.expectEqual(3, m.flowItems(.{ .panel = p }, r).len);
}

test "tiles, blanks, runs and breaks are inserted and removed in flow order" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("board", 200, 100);
    const key = try m.addPrototype("key", .{ .widths = &.{ 1, 1.25, 1.5 } });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "keys", .origin = .{ .x = 5, .y = 95 }, .prototype = key, .count = 1, .length = 2, .pitch = 19.05 });
    _ = try m.insertTile(.{ .panel = p }, r, 0, key, 1);
    _ = try m.insertTile(.{ .panel = p }, r, 1, key, 1);
    // T1 T2; insert a 1.5 u tile between them, and a blank before it.
    const t = try m.insertTile(.{ .panel = p }, r, 1, key, 1.5);
    const b = try m.insertBlank(.{ .panel = p }, r, 1, 0.25);
    const items = m.flowItems(.{ .panel = p }, r);
    try std.testing.expectEqual(4, items.len);
    // A blank is a tile of the built-in Blank prototype.
    try std.testing.expectEqual(b, items[1].tileOf().?);
    try std.testing.expectEqual(0.25, m.tileConst(b).w);
    try std.testing.expectEqualStrings("B1", m.tileConst(b).designator);
    try std.testing.expect(m.proto(m.tileConst(b).prototype).spacer);
    try std.testing.expectEqual(m.blank_prototype.?, try m.blankPrototype());
    try std.testing.expectEqual(t, items[2].tileOf().?);
    try std.testing.expectEqualStrings("T3", m.tileConst(t).designator);
    try std.testing.expectEqual(1.5, m.tileConst(t).w);
    // Removing the blank, then the tile.
    try m.removeAt(.{ .panel = p }, r, 1);
    try m.removeAt(.{ .panel = p }, r, 1);
    const left = m.flowItems(.{ .panel = p }, r);
    try std.testing.expectEqual(2, left.len);
    try std.testing.expectEqual(null, m.findTile("T3"));
    try std.testing.expectError(error.NoSuchItem, m.removeAt(.{ .panel = p }, r, 5));
    // A new tile takes the lowest free designator.
    _ = try m.insertTile(.{ .panel = p }, r, 0, key, 1);
    try std.testing.expect(m.findTile("T3") != null);
    // Text and equations share the flow with the tiles, and a hard break
    // goes between any two items.
    try m.insertRun(.{ .panel = p }, r, 1, .{ .content = "x = \\frac{1}{2}" });
    _ = try m.insertBreak(.{ .panel = p }, r, 2);
    const mixed = m.flowItems(.{ .panel = p }, r);
    try std.testing.expectEqual(5, mixed.len);
    try std.testing.expectEqualStrings("x = \\frac{1}{2}", mixed[1].what.run.content);
    try std.testing.expect(mixed[2].what == .hard_break);
    try m.setRunContent(.{ .panel = p }, r, 1, "word");
    try std.testing.expectEqualStrings("word", m.flowItems(.{ .panel = p }, r)[1].what.run.content);
    try std.testing.expectError(error.NoSuchItem, m.setRunContent(.{ .panel = p }, r, 0, "x"));
}

test "tracks sized to a text style are one line pitch thick, and keep the style" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("board", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 3 });
    // A 4.2 mm line pitch (the caller measures it from the style's font).
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "text", .origin = .{ .x = 5, .y = 95 }, .style = body, .count = 3, .length = 20, .pitch = 4.2 });
    const region = m.panels.items[p].regions.items[r];
    try std.testing.expectEqual(body, region.style.?);
    try std.testing.expectEqual(null, region.prototype);
    try std.testing.expectEqual(20, region.w);
    try std.testing.expectEqual(3, region.h);
    try std.testing.expectApproxEqAbs(@as(f64, 4.2), region.boxAt(m.posOf(region), .{ .across = 1 }).height(), 1e-9);
    try std.testing.expectError(error.NoSuchStyle, m.addTracks(.{ .panel = p }, .{ .name = "x", .origin = .{ .x = 0, .y = 0 }, .style = @fromBackingInt(@intCast(9999)), .count = 1, .length = 2, .pitch = 4 }));
    try std.testing.expectError(error.NoSuchPrototype, m.addTracks(.{ .panel = p }, .{ .name = "x", .origin = .{ .x = 0, .y = 0 }, .count = 1, .length = 2, .pitch = 4 }));
}

/// A small dot of line art at `at` on panel `panel`, named `name` (tests:
/// an object to place, move and group). Returns its index there.
fn testDot(m: *Model, panel: usize, name: []const u8, at: geom.Point) !usize {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const prim: art_.Primitive = .{ .circle = 1 };
    return m.addArt(panel, .{ .name = name, .at = at, .shapes = try art_.primitive(arena.allocator(), name, prim, .{}), .prim = prim });
}

test "a canvas: units chosen up front, no sheet; it holds containers, never content of its own" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const ci = try m.startCanvas(.mil);
    const c: Parent = .{ .space = ci };
    try std.testing.expect(c.eql(m.canvas().?));
    try std.testing.expectEqual(Units.mil, m.units);
    try std.testing.expect(!m.has_sheet);
    try std.testing.expectError(error.NoRoom, m.startCanvas(.mm));
    // No panel stands in for the canvas.
    try std.testing.expectEqual(0, m.panels.items.len);
    // A content layout set straight on it, anywhere, even far from the
    // origin or at negative positions.
    const key = try m.addPrototype("key", .{ .unit = 10 });
    const r = try m.addTracks(c, .{ .name = "keys", .origin = .{ .x = -500, .y = 1200 }, .prototype = key, .count = 1, .length = 3, .pitch = 10 });
    try std.testing.expectEqual(Member{ .region = .{ .parent = c, .index = r } }, m.locate(m.regionsIn(c)[r].id).?);
    try std.testing.expectEqual(ci, m.spaceOfId(m.regionsIn(c)[r].id).?);
    // A panel too can go anywhere: there is no sheet to keep to.
    const p = try m.placePanel("Part", .{ .w = 50, .h = 20 }, .{ .x = 5000, .y = -5000 });
    try std.testing.expect(m.compliant(p));
    m.setCanvasUnits(.mm);
    try std.testing.expectEqual(Units.mm, m.units);
    try std.testing.expectApproxEqAbs(@as(f64, 39.37007874), Units.mil.perMm(), 1e-6);
}

test "frames are spaces: moving keeps coordinates and IDs, and arrives as one group; a group moves as one" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const c: Parent = .{ .space = try m.startCanvas(.mm) };
    // On the canvas: a panel holding line art, and a track set straight
    // on the canvas.
    const p = try m.placePanel("Front", .{ .w = 50, .h = 30 }, .{ .x = 10, .y = 10 });
    _ = try testDot(&m, p, "Dot", .{ .x = 5, .y = 8 });
    const key = try m.addPrototype("key", .{ .unit = 10 });
    const r = try m.addTracks(c, .{ .name = "keys", .origin = .{ .x = 100, .y = 50 }, .prototype = key, .count = 1, .length = 3, .pitch = 10 });
    _ = try m.insertTile(c, r, 0, key, 1);
    const pid = m.panels.items[p].id;
    const rid = m.regionsIn(c)[r].id;
    const f = try m.addFrame("Frame 1", null);
    try std.testing.expectEqual(1, f);
    const fp: Parent = .{ .space = f };
    const g = try m.moveToSpace(&.{ pid, rid }, f);
    // Panels change space, their line art with them; the track is set on
    // the frame; coordinates and IDs kept.
    try std.testing.expectEqual(f, m.spaceOf(p));
    try std.testing.expectEqual(10, m.posOf(m.panels.items[p]).x);
    try std.testing.expectEqual(1, m.panels.items[p].art.items.len);
    try std.testing.expectEqual(0, m.regionsIn(c).len);
    try std.testing.expectEqual(Member{ .region = .{ .parent = fp, .index = 0 } }, m.locate(rid).?);
    // Line art goes only with its panel.
    try std.testing.expectError(error.NoRoom, m.moveToSpace(&.{m.panels.items[p].art.items[0].id}, 0));
    // One group, named after where it came from; one move places all.
    const group = m.group(g).?;
    try std.testing.expectEqualStrings("from Canvas", m.nameOf(group));
    try std.testing.expectEqual(2, group.members.items.len);
    try m.moveGroup(g, -10, 5);
    try std.testing.expectEqual(0, m.posOf(m.panels.items[p]).x);
    try std.testing.expectEqual(90, m.posOf(m.regionsIn(fp)[0]).x);
    // Copying leaves the original, and copies get new IDs (and tiles new
    // designators).
    const tiles_before = m.tiles.items.len;
    const cg = try m.copyToSpace(&.{pid}, 0);
    try std.testing.expectEqual(f, m.spaceOf(p));
    const copy_id = m.group(cg).?.members.items[0];
    try std.testing.expect(copy_id != pid);
    try std.testing.expectEqual(0, m.spaceOfId(copy_id).?);
    try std.testing.expectEqual(tiles_before, m.tiles.items.len);
    _ = try m.copyToSpace(&.{rid}, 0);
    try std.testing.expectEqual(tiles_before + 1, m.tiles.items.len);
    try std.testing.expectEqualStrings("T2", m.tiles.items[tiles_before].designator);
    // A frame's boundary, as Fit frame sets it.
    try m.setFrameBound(f, .{ .x0 = -5, .y0 = 0, .x1 = 150, .y1 = 100 });
    try std.testing.expectEqual(150, m.spaces.items[f].bound.?.x1);
    try std.testing.expectError(error.NoSuchItem, m.setFrameBound(0, .{ .x0 = 0, .y0 = 0, .x1 = 1, .y1 = 1 }));
    // Objects of two spaces cannot move together.
    try std.testing.expectError(error.NoSuchItem, m.moveToSpace(&.{ pid, copy_id }, 0));
    try m.ungroup(g);
    try std.testing.expectEqual(null, m.group(g));
}

test "groups made in place nest, survive other objects going, move as one, and ungroup into their parent" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 200);
    var ids: [4]ObjectId = undefined;
    for (&ids, 0..) |*id, i| {
        const li = try testDot(&m, c, "L", .{ .x = @floatFromInt(i * 10), .y = 0 });
        id.* = m.panels.items[c].art.items[li].id;
    }
    // A and B grouped; that group and C grouped: nested.
    const inner = try m.makeGroup(&.{ ids[0], ids[1] }, "inner");
    const outer = try m.makeGroup(&.{ inner, ids[2] }, "outer");
    try std.testing.expectEqual(outer, m.topLevel(ids[0]));
    try std.testing.expectEqual(inner, m.parentGroup(ids[0]).?);
    var all: std.ArrayList(ObjectId) = .empty;
    try m.leaves(outer, &all);
    try std.testing.expectEqual(3, all.items.len);
    // Removing D (in no group) and then C: the groups stay, minus C.
    m.removeArt(c, 3);
    m.removeArt(c, 2);
    try std.testing.expectEqual(1, m.group(outer).?.members.items.len);
    // One move moves everything left in it, by ID.
    try m.moveGroup(outer, 5, 0);
    try std.testing.expectEqual(5, m.panels.items[c].art.items[0].at.x);
    try std.testing.expectEqual(15, m.panels.items[c].art.items[1].at.x);
    // Ungrouping the inner group hands its members to the outer one.
    try m.ungroup(inner);
    try std.testing.expectEqual(2, m.group(outer).?.members.items.len);
    try std.testing.expectEqual(outer, m.parentGroup(ids[0]).?);
    // Removing the last members removes the emptied group.
    m.removeArt(c, 0);
    m.removeArt(c, 0);
    try std.testing.expectEqual(null, m.group(outer));
}

test "releasing a panel sets its content layouts on its workspace; one holding line art is refused" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const c: Parent = .{ .space = try m.startCanvas(.mm) };
    const p = try m.placePanel("Front", .{ .w = 100, .h = 60 }, .{ .x = 10, .y = 10 });
    const key = try m.addPrototype("key", .{ .unit = 10 });
    _ = try m.addTracks(.{ .panel = p }, .{ .name = "keys", .origin = .{ .x = 30, .y = 40 }, .prototype = key, .count = 1, .length = 3, .pitch = 10 });
    const g = try m.makeGroup(&.{m.panels.items[p].id}, "g");
    try std.testing.expectEqual(ObjectId.none, try m.releasePanel(p));
    try std.testing.expectEqual(0, m.panels.items.len);
    // Where it was, now in the canvas's coordinates; the group went with
    // its only member.
    try std.testing.expectEqual(1, m.regionsIn(c).len);
    try std.testing.expectEqual(40, m.posOf(m.regionsIn(c)[0]).x);
    try std.testing.expectEqual(null, m.group(g));
    const q = try m.placePanel("Back", .{ .w = 100, .h = 60 }, .{ .x = 0, .y = 0 });
    _ = try testDot(&m, q, "Dot", .{ .x = 5, .y = 5 });
    try std.testing.expectError(error.NoRoom, m.releasePanel(q));
}

test "a view shows another space live, at a scale, and views that would show themselves are refused" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const f = try m.addFrame("Front", .{ .x0 = 0, .y0 = 0, .x1 = 100, .y1 = 50 });
    const g = try m.addFrame("Back", null);
    // A view of the front frame on the canvas, at half size.
    const v = try m.addView(0, f, .{ .x = 200, .y = 10 }, 0.5);
    const view = m.spaces.items[0].views.items[v];
    try std.testing.expectEqualStrings("View of Front", m.nameOf(view));
    try std.testing.expect(view.id != .none);
    // The frame's corner lands at the view's place; its far corner at half.
    const far = view.toHost(m.posOf(view), .{ .x = 0, .y = 0 }, .{ .x = 100, .y = 50 });
    try std.testing.expectEqual(250, far.x);
    try std.testing.expectEqual(35, far.y);
    // A space in itself, or in a space it shows, is refused.
    try std.testing.expectError(error.ViewCycle, m.addView(f, f, .{ .x = 0, .y = 0 }, 1));
    try std.testing.expectError(error.ViewCycle, m.addView(f, 0, .{ .x = 0, .y = 0 }, 1));
    // Front shows Back; Back may not then show Front, or the canvas.
    _ = try m.addView(f, g, .{ .x = 0, .y = 0 }, 1);
    try std.testing.expectError(error.ViewCycle, m.addView(g, f, .{ .x = 0, .y = 0 }, 1));
    try std.testing.expectError(error.ViewCycle, m.addView(g, 0, .{ .x = 0, .y = 0 }, 1));
    // The canvas may show Back too: no loop.
    _ = try m.addView(0, g, .{ .x = 0, .y = 100 }, 2);
    try m.setViewScale(0, v, 0.25);
    try m.moveView(0, v, .{ .x = 5, .y = 5 });
    try std.testing.expectEqual(0.25, m.spaces.items[0].views.items[v].scale);
    m.removeView(0, v);
    try std.testing.expectEqual(1, m.spaces.items[0].views.items.len);
}

test "layers: a background image under a panel, and blending on an engrave layer flagged" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const sp = m.spaces.items[0];
    // Every space starts with one layer, its base.
    try std.testing.expectEqual(1, sp.layers.items.len);
    try std.testing.expectEqual(sp.base_layer, sp.layers.items[0].id);
    // A background layer, moved under the base layer, half opaque.
    var buf: [32]u8 = undefined;
    const bg = try m.addLayer(0, m.nextLayerName(0, &buf));
    try std.testing.expectEqualStrings("Layer2", m.nameOf(m.spaces.items[0].layers.items[bg]));
    const at = try m.moveLayer(0, bg, false);
    try std.testing.expectEqual(0, at);
    var l = m.layerLook(0, 0);
    l.opacity = 0.5;
    try m.setLayer(0, 0, "Background", l);
    const bg_id = m.spaces.items[0].layers.items[0].id;
    // An image 400 × 200 px placed 100 mm wide: 50 mm tall, 101.6 dpi.
    const im = try m.addImage(0, "photo.png", "not decoded here", .png, 400, 200, .{ .x0 = 0, .y0 = 0, .x1 = 100, .y1 = 50 }, bg_id);
    const image = m.spaces.items[0].images.items[im];
    try std.testing.expectEqual(50, image.h);
    try std.testing.expectApproxEqAbs(101.6, image.dpi(), 1e-9);
    // A panel on the base layer, above it.
    const p = try m.placePanel("Front", .{ .w = 60, .h = 30 }, .{ .x = 10, .y = 10 });
    try std.testing.expectEqual(1, m.spaces.items[0].layerIndex(m.panelLayer(p)).?);
    // The image prints under 150 dpi: flagged. Blending on a print layer
    // is not.
    {
        const issues = try m.layerIssues(std.testing.allocator);
        defer std.testing.allocator.free(issues);
        try std.testing.expectEqual(1, issues.len);
        try std.testing.expectEqual(.low_resolution, issues[0].kind);
    }
    // Set to engrave, the half-opaque layer is flagged; resolution is not
    // checked for engraving here.
    l = m.layerLook(0, 0);
    l.output = .engrave;
    l.blend = .multiply;
    try m.setLayer(0, 0, "Background", l);
    {
        const issues = try m.layerIssues(std.testing.allocator);
        defer std.testing.allocator.free(issues);
        try std.testing.expectEqual(1, issues.len);
        try std.testing.expectEqual(.blend_ignored, issues[0].kind);
        try std.testing.expectEqual(0, issues[0].layer);
    }
    // A layer in use cannot be removed, nor the base layer; an empty one
    // can.
    try std.testing.expectError(error.NoRoom, m.removeLayer(0, 0));
    try std.testing.expectError(error.NoRoom, m.removeLayer(0, 1));
    m.removeImage(0, im);
    try m.removeLayer(0, 0);
    try std.testing.expectEqual(1, m.spaces.items[0].layers.items.len);
    // A frame has its own base layer; a panel moved there lands on it.
    const f = try m.addFrame("F", null);
    try std.testing.expectEqual(1, m.spaces.items[f].layers.items.len);
    _ = try m.moveToSpace(&.{m.panels.items[p].id}, f);
    try std.testing.expectEqual(.none, m.panelLayer(p));
}

test "a flow is edited in place: typed into, deleted across items, broken and joined" {
    const gpa = std.testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 100, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "T", .origin = .{ .x = 0, .y = 90 }, .style = body, .count = 4, .length = 40, .pitch = 6 });
    const items = &m.flowOf(.{ .panel = p }, r).items;
    // Typing into an empty flow makes a run; more goes on its end.
    var at = try m.insertText(.{ .panel = p }, r, .{ .index = 0 }, "Hello", body);
    try std.testing.expectEqual(FlowPos{ .index = 1 }, at);
    at = try m.insertText(.{ .panel = p }, r, at, " world {1}", body);
    try std.testing.expectEqualStrings("Hello world \\{1\\}", items.items[0].what.run.content);
    // A paragraph broken inside it: two runs either side of a separator.
    at = try m.breakAt(.{ .panel = p }, r, .{ .index = 0, .offset = 5 }, true);
    try std.testing.expectEqual(@as(usize, 3), items.items.len);
    try std.testing.expectEqualStrings("Hello", items.items[0].what.run.content);
    try std.testing.expectEqualStrings(" world \\{1\\}", items.items[2].what.run.content);
    try std.testing.expectEqual(FlowPos{ .index = 2 }, at);
    // Deleting across the separator joins the runs again, less what lay
    // between: "Hel" + "orld {1}".
    at = try m.deleteRange(.{ .panel = p }, r, .{ .index = 0, .offset = 3 }, .{ .index = 2, .offset = 2 });
    try std.testing.expectEqual(@as(usize, 1), items.items.len);
    try std.testing.expectEqualStrings("Helorld \\{1\\}", items.items[0].what.run.content);
    try std.testing.expectEqual(FlowPos{ .index = 0, .offset = 3 }, at);
    // Copied as plain text.
    const text = try m.flowText(gpa, .{ .panel = p }, r, .{ .index = 0, .offset = 0 }, .{ .index = 1 });
    defer gpa.free(text);
    try std.testing.expectEqualStrings("Helorld {1}", text);
    // Deleting a whole run takes it away.
    _ = try m.deleteRange(.{ .panel = p }, r, .{ .index = 0 }, .{ .index = 1 });
    try std.testing.expectEqual(@as(usize, 0), items.items.len);
    // Pasted lines become paragraphs.
    at = try m.insertText(.{ .panel = p }, r, .{ .index = 0 }, "one\ntwo", body);
    try std.testing.expectEqual(@as(usize, 3), items.items.len);
    try std.testing.expect(items.items[1].what == .paragraph);
}

test "an equation is its own item: put in a run of text, kept apart from it" {
    const gpa = std.testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 100, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "T", .origin = .{ .x = 0, .y = 90 }, .style = body, .count = 4, .length = 40, .pitch = 6 });
    const items = &m.flowOf(.{ .panel = p }, r).items;
    _ = try m.insertText(.{ .panel = p }, r, .{ .index = 0 }, "area is ", body);
    // Inside the text: the run splits either side of the new equation.
    const eq = try m.insertEquation(.{ .panel = p }, r, .{ .index = 0, .offset = 4 }, body);
    try std.testing.expectEqual(@as(usize, 1), eq);
    try std.testing.expectEqual(@as(usize, 3), items.items.len);
    try std.testing.expect(items.items[1].what.run.equation);
    try std.testing.expectEqualStrings("area", items.items[0].what.run.content);
    try std.testing.expectEqualStrings(" is ", items.items[2].what.run.content);
    items.items[1].what.run.content = "\\frac{a}{}";
    // Typed into an empty slot, it goes into the equation.
    var at = try m.insertText(.{ .panel = p }, r, .{ .index = 1, .offset = 9 }, "2", body);
    try std.testing.expectEqualStrings("\\frac{a}{2}", items.items[1].what.run.content);
    // Typed just before it or just after it, it goes into the text.
    at = try m.insertText(.{ .panel = p }, r, .{ .index = 1 }, ":", body);
    try std.testing.expectEqualStrings("area:", items.items[0].what.run.content);
    try std.testing.expectEqual(FlowPos{ .index = 1 }, at);
    at = try m.insertText(.{ .panel = p }, r, .{ .index = 2 }, "x", body);
    try std.testing.expectEqual(@as(usize, 3), items.items.len);
    try std.testing.expectEqualStrings("x is ", items.items[2].what.run.content);
    // Deleting the end of the text before it leaves the two apart.
    at = try m.deleteRange(.{ .panel = p }, r, .{ .index = 0, .offset = 2 }, .{ .index = 1 });
    try std.testing.expectEqual(@as(usize, 3), items.items.len);
    try std.testing.expectEqualStrings("ar", items.items[0].what.run.content);
    try std.testing.expectEqualStrings("\\frac{a}{2}", items.items[1].what.run.content);
    // At the end of an equation a new one goes after it.
    try std.testing.expectEqual(@as(usize, 2), try m.insertEquation(.{ .panel = p }, r, .{ .index = 1, .offset = 3 }, body));
}

test "a panel made from an enclosed sketch: cut by nesting, following its sketch" {
    const gpa = std.testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    const c: Parent = .{ .space = try m.startCanvas(.mm) };
    const si = try m.addSketch(0, "Plate", .{ .x = 10, .y = 20 });
    const al = m.a();
    const P = struct {
        fn f(x: f64, y: f64) geom.Point {
            return .{ .x = x, .y = y };
        }
    }.f;
    const sk = &m.sketches.items[si].sketch;
    // A 40 × 30 outline, a hole in it, and an island in the hole.
    const bottom = try sk.addSegment(al, P(0, 0), P(40, 0), false);
    const right = try sk.addSegment(al, P(40, 0), P(40, 30), false);
    const top = try sk.addSegment(al, P(40, 30), P(0, 30), false);
    const left = try sk.addSegment(al, P(0, 30), P(0, 0), false);
    const sides = [_]sketch_.GeomId{ bottom, right, top, left };
    for (0..4) |k| _ = try sk.addConstraint(al, .{ .kind = .{ .coincident = .{ .{ .geom = sides[k], .role = .end }, .{ .geom = sides[(k + 1) % 4], .role = .start } } } });
    _ = try sk.addCircle(al, P(28, 15), 8, false);
    _ = try sk.addCircle(al, P(28, 15), 3, false);
    // A track on the canvas inside the outline, and one outside it.
    const st = try m.addStyle("Body", .{ .cap_height = 2 });
    _ = try m.addTracks(c, .{ .name = "in", .origin = .{ .x = 12, .y = 40 }, .style = st, .count = 1, .length = 1, .pitch = 5 });
    _ = try m.addTracks(c, .{ .name = "out", .origin = .{ .x = 100, .y = 100 }, .style = st, .count = 1, .length = 1, .pitch = 5 });
    const pi = try m.makeSketchPanel(0, 0);
    const p = m.panels.items[pi];
    try std.testing.expectEqual(@as(usize, 0), m.spaces.items[0].sketch_views.items.len);
    try std.testing.expectApproxEqAbs(@as(f64, 10), m.posOf(p).x, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 40), p.w, 1e-9);
    // Outline, hole, island: even-odd, the outline first.
    const edge = p.edge.?.shapes[0].outline;
    try std.testing.expectEqual(@as(usize, 3), edge.wires.len);
    try std.testing.expectApproxEqAbs(@as(f64, 40), edge.wires[0].bounds().width(), 1e-9);
    // The track inside came onto the panel, where it was.
    try std.testing.expectEqual(@as(usize, 1), p.regions.items.len);
    try std.testing.expectApproxEqAbs(@as(f64, 12), m.posOf(p).x + m.posOf(p.regions.items[0]).x, 1e-9);
    // Without islands: the outline and the hole only.
    try m.setPanelIslands(pi, false);
    try std.testing.expectEqual(@as(usize, 2), m.panels.items[pi].edge.?.shapes[0].outline.wires.len);
    // The sketch grows to the left: the panel follows, its track stays put.
    try m.setPanelIslands(pi, true);
    _ = try m.editSketch(si, .{ .drag = .{ .p = .{ .geom = bottom, .role = .start }, .to = P(-5, 0) } });
    const q = m.panels.items[pi];
    try std.testing.expectApproxEqAbs(@as(f64, 5), m.posOf(q).x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f64, 12), m.posOf(q).x + m.posOf(q.regions.items[0]).x, 1e-6);
    // A sketch with two separate outlines does not make one panel.
    const two = try m.addSketch(0, "Two", .{ .x = 200, .y = 0 });
    const sk2 = &m.sketches.items[two].sketch;
    _ = try sk2.addCircle(al, P(0, 0), 2, false);
    _ = try sk2.addCircle(al, P(10, 0), 2, false);
    try std.testing.expectError(error.NotEnclosed, m.makeSketchPanel(0, 0));
    // While a panel is made from it, a sketch stays.
    try std.testing.expectError(error.SketchInUse, m.removeSketch(si));
    // Released, the panel is a view of its sketch again, its track loose.
    _ = try m.releasePanel(pi);
    try std.testing.expectEqual(@as(usize, 2), m.spaces.items[0].sketch_views.items.len);
    try std.testing.expectEqual(m.sketches.items[si].id, m.spaces.items[0].sketch_views.items[1].sketch);
    try m.removeSketch(si);
}

test "spaces, prototypes, styles and tiles are connected by ID; a panel given no space goes on the canvas" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("P", 50, 30);
    const f = try m.addFrame("Frame 1", null);
    try std.testing.expectEqual(m.spaces.items[0].id, m.panels.items[p].space);
    try std.testing.expect(m.inSpace(p, 0));
    try std.testing.expect(!m.inSpace(p, f));
    // A workspace stands for itself: no panel stands in for it.
    m.removePanel(p);
    try std.testing.expectEqual(0, m.panels.items.len);
    try std.testing.expectEqual(Parent{ .space = f }, m.parentOfId(m.spaces.items[f].id).?);
    // Tiles are found by their IDs, which are not positions.
    const t = try m.addTile(.{ .designator = "A" });
    try std.testing.expect(@backingInt(t) >= m.tiles.items.len);
    try std.testing.expectEqualStrings("A", m.tileConst(t).designator);
    try std.testing.expectEqual(t, m.findTile("A").?);
}

test "a tile's track text reads back as set; a stamp's new prototype leaves a tile given its own" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("P", 50, 30);
    const key = try m.addPrototype("key", .{ .tracks = &.{.{ .name = "top" }} });
    const tall = try m.addPrototype("tall", .{ .tracks = &.{.{ .name = "top", .major = .column }} });
    const other = try m.addPrototype("other", .{});
    const g = try m.addGrid(.{ .panel = p }, .{ .x = 10, .y = 20 }, .{ .cols = 2, .rows = 1, .pitch_x = 10, .pitch_y = 10 });
    const st = try m.addStamp(.{ .panel = p }, g, .{ .name = "Keys", .prototype = key, .w = 8, .h = 8 });
    const a = try m.addInstance(.{ .panel = p }, g, st, 0, 0);
    const b = try m.addInstance(.{ .panel = p }, g, st, 1, 0);
    const top = m.tileTrackNamed(a, "top").?;
    try m.setTileTrackText(a, top, "ON\nOFF");
    const text = try m.tileTrackText(std.testing.allocator, a, top);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("ON\nOFF", text);
    try std.testing.expectEqual(@as(usize, 3), m.tileFlow(a, top).?.items.items.len);
    try m.setTilePrototype(b, tall);
    var next = m.panels.items[p].grids.items[g].stamps.items[st];
    next.prototype = other;
    try m.setStamp(.{ .panel = p }, g, st, next);
    try std.testing.expectEqual(other, m.tileConst(a).prototype);
    try std.testing.expectEqual(tall, m.tileConst(b).prototype);
}

test "ready-made shape sketches are fully constrained, sized by their parameters" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();
    for ([_]ShapeSketch{ .circle, .rectangle, .rounded_rectangle, .slot, .hexagon }) |kind| {
        const si = try m.addShapeSketch(kind);
        const sk = &m.sketches.items[si].sketch;
        const an = try sk.analyse(std.testing.allocator, scratch.allocator());
        std.testing.expect(an.fully_constrained and an.redundant.len == 0 and an.conflicting.len == 0) catch |err| {
            std.debug.print("{s}: dof {d}, redundant {any}, conflicting {d}\n", .{ @tagName(kind), an.dof, an.redundant, an.conflicting.len });
            for (an.redundant) |ci| std.debug.print("  {any}\n", .{sk.constraints.items[ci].kind});
            return err;
        };
        // Resized by its parameters, its outline keeps centred.
        try sk.setParam(m.a(), "w", "20");
        try sk.setParam(m.a(), "h", "8");
        _ = try sk.solve(std.testing.allocator);
        const profiles = try sk.profiles(scratch.allocator());
        try std.testing.expectEqual(@as(usize, 1), profiles.wires.len);
        try std.testing.expectEqual(@as(usize, 0), profiles.open);
        const bx = profiles.wires[0].bounds();
        try std.testing.expectApproxEqAbs(@as(f64, 20), bx.width(), 1e-6);
        if (kind != .circle) try std.testing.expectApproxEqAbs(@as(f64, 8), bx.height(), 1e-6);
        try std.testing.expectApproxEqAbs(@as(f64, 0), (bx.x0 + bx.x1) / 2, 1e-6);
    }
}

test "generated names: identifiers, numbered within their container" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 100);
    const q = try m.addPanel("other", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    var buf: [32]u8 = undefined;
    // Within a panel: tracks, grids and art share one namespace.
    try std.testing.expectEqualStrings("Track1", m.freshName(&buf, .{ .panel = p }, "Track"));
    _ = try m.addTracks(.{ .panel = p }, .{ .name = "Track1", .origin = .{ .x = 0, .y = 90 }, .style = body, .kind = .track, .count = 1, .length = 40, .pitch = 6 });
    try std.testing.expectEqualStrings("Track2", m.freshName(&buf, .{ .panel = p }, "Track"));
    // Another panel is another container.
    try std.testing.expectEqualStrings("Track1", m.freshName(&buf, .{ .panel = q }, "Track"));
    _ = try m.addGrid(.{ .panel = p }, .{ .x = 0, .y = 0 }, .{ .cols = 2, .rows = 2, .pitch_x = 10, .pitch_y = 10 });
    try std.testing.expectEqualStrings("Grid1", m.nameOf(m.panels.items[p].grids.items[0]));
    // A typed name made an identifier when it must be one: kept when free.
    try std.testing.expectEqualStrings("RoundedRectangle", m.freshOrSame(&buf, .{ .panel = p }, "Rounded rectangle", "Shape"));
    try std.testing.expectEqualStrings("Track11", m.freshOrSame(&buf, .{ .panel = p }, "Track1", "Shape"));
    try std.testing.expectEqualStrings("Paragraph1", m.nextParagraphStyleName(&buf));
}

test "name paths: a panel's track, a flow's key, a collection's member, quoted names" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("PC keyboard", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "Row1", .origin = .{ .x = 0, .y = 90 }, .style = body, .kind = .track, .count = 1, .length = 40, .pitch = 6 });
    try std.testing.expectEqual(Model.Ref{ .region = .{ .parent = .{ .panel = p }, .region = r } }, m.resolve("\"PC keyboard\".Row1").?);
    try std.testing.expectEqual(Model.Ref{ .style = body }, m.resolve("Styles.Body").?);
    // A member of a collection by its name alone.
    try std.testing.expectEqual(Model.Ref{ .style = body }, m.resolve("Body").?);
    try std.testing.expectEqual(Model.Ref{ .collection = .flows }, m.resolve("Flows").?);
    // Alone, Row1 is the flow that took the track's name; the track is the
    // panel's.
    try std.testing.expectEqual(Model.Ref{ .flow = m.trackFlow(.{ .panel = p }, r).?.id }, m.resolve("Row1").?);
    try std.testing.expect(m.resolve("Nowhere") == null);
    try std.testing.expect(m.resolve("\"PC keyboard\".Row2") == null);
    try std.testing.expect(m.resolve("\"unclosed") == null);
    // Keys within their flow, from the flow or a track of it.
    const proto = try m.addPrototype("Key", .{});
    const t = try m.addTile(.{ .designator = "K1", .prototype = proto });
    try m.flow(.{ .panel = p }, r).append(m.a(), .{ .what = .{ .tile = t } });
    const flow_name = m.trackFlow(.{ .panel = p }, r).?.name;
    var buf: [64]u8 = undefined;
    try std.testing.expectEqual(Model.Ref{ .tile = t }, m.resolve(std.fmt.bufPrint(&buf, "{s}.K1", .{flow_name}) catch unreachable).?);
    try std.testing.expectEqual(Model.Ref{ .tile = t }, m.resolve("\"PC keyboard\".Row1.K1").?);
}

test "flows: a track drawn has its own; joining makes one flow, unjoining gives the track a new one" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const a = try m.addTracks(.{ .panel = p }, .{ .name = "A", .origin = .{ .x = 0, .y = 90 }, .style = body, .count = 2, .length = 40, .pitch = 6 });
    const b = try m.addTracks(.{ .panel = p }, .{ .name = "B", .origin = .{ .x = 50, .y = 90 }, .style = body, .count = 2, .length = 40, .pitch = 6 });
    try std.testing.expectEqual(2, m.flows.items.len);
    try std.testing.expectEqualStrings("A", m.trackFlow(.{ .panel = p }, a).?.name);
    // A second flow named alike gets a generated name (an identifier,
    // numbered among the flows).
    try std.testing.expectEqualStrings("Flow1", m.flows.items[m.flowIndex(try m.addFlow("A")).?].name);
    try m.removeFlow(m.flows.items[2].id);
    _ = try m.insertText(.{ .panel = p }, a, .{ .index = 0 }, "first", body);
    _ = try m.insertText(.{ .panel = p }, b, .{ .index = 0 }, "second", body);
    try m.joinTracks(.{ .panel = p }, a, b);
    // One flow through both, A's content then B's as a new paragraph.
    try std.testing.expectEqual(1, m.flows.items.len);
    try std.testing.expectEqual(m.trackFlow(.{ .panel = p }, a), m.trackFlow(.{ .panel = p }, b));
    try std.testing.expectEqual(3, m.flowItems(.{ .panel = p }, b).len);
    try std.testing.expectEqual(3, m.ownItems(.{ .panel = p }, a).len);
    try std.testing.expectEqual(0, m.ownItems(.{ .panel = p }, b).len);
    try std.testing.expectEqual(b, m.threadAfter(.{ .panel = p }, a).?.region);
    try std.testing.expectEqual(a, m.threadHead(.{ .panel = p }, b).region);
    // A out: the flow keeps everything and starts in B; A has a new one.
    try m.unjoinTrack(.{ .panel = p }, a);
    try std.testing.expectEqual(2, m.flows.items.len);
    try std.testing.expectEqual(3, m.ownItems(.{ .panel = p }, b).len);
    try std.testing.expectEqual(0, m.flowItems(.{ .panel = p }, a).len);
    try std.testing.expect(m.threadAfter(.{ .panel = p }, b) == null);
}

test "tracks: removed, the flow goes on in the rest; the last one's text kept unplaced" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const a = try m.addTracks(.{ .panel = p }, .{ .name = "A", .origin = .{ .x = 0, .y = 90 }, .style = body, .kind = .track, .count = 1, .length = 40, .pitch = 6 });
    const b = try m.addTracks(.{ .panel = p }, .{ .name = "B", .origin = .{ .x = 0, .y = 80 }, .style = body, .kind = .track, .count = 1, .length = 40, .pitch = 6 });
    try std.testing.expectEqual(1, m.panels.items[p].regions.items[a].h);
    _ = try m.insertText(.{ .panel = p }, a, .{ .index = 0 }, "words", body);
    const flow = m.trackFlow(.{ .panel = p }, a).?.id;
    try m.assignTrack(.{ .panel = p }, b, flow, null);
    try std.testing.expectEqual(1, m.flows.items.len);
    try m.removeRegion(.{ .panel = p }, a);
    // B, now first, holds the flow.
    try std.testing.expectEqual(1, m.panels.items[p].regions.items.len);
    try std.testing.expectEqual(1, m.flowItems(.{ .panel = p }, 0).len);
    try m.removeRegion(.{ .panel = p }, 0);
    try std.testing.expectEqual(1, m.flows.items.len);
    try std.testing.expectEqual(0, m.flows.items[0].trackCount());
}

test "tracks: turned to run down, a track keeps its length and stays one thick; not while it shares its flow" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const a = try m.addTracks(.{ .panel = p }, .{ .name = "A", .origin = .{ .x = 0, .y = 90 }, .style = body, .kind = .track, .count = 1, .length = 40, .pitch = 6 });
    try m.setOrientation(.{ .panel = p }, a, -90, 90);
    const r = m.panels.items[p].regions.items[a];
    try std.testing.expectEqual(Major.column, r.major());
    try std.testing.expectEqual(1, r.w);
    try std.testing.expectEqual(40, r.h);
    try std.testing.expect(r.supported());
    // At an angle: kept, not supported yet.
    try m.setOrientation(.{ .panel = p }, a, -80, 90);
    try std.testing.expect(!m.panels.items[p].regions.items[a].supported());
    try m.setOrientation(.{ .panel = p }, a, 0, 0);
    const b = try m.addTracks(.{ .panel = p }, .{ .name = "B", .origin = .{ .x = 0, .y = 80 }, .style = body, .kind = .track, .count = 1, .length = 40, .pitch = 6 });
    try m.assignTrack(.{ .panel = p }, b, m.trackFlow(.{ .panel = p }, a).?.id, null);
    try std.testing.expectError(error.BadJoin, m.setOrientation(.{ .panel = p }, a, -90, 90));
    // Rotation alone is any track's own.
    try m.setOrientation(.{ .panel = p }, a, 0, 180);
}

test "flows: a panel's copy gets copies of its flows; a panel removed leaves its text unplaced" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 100);
    const q = try m.addPanel("other", 200, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const a = try m.addTracks(.{ .panel = p }, .{ .name = "A", .origin = .{ .x = 0, .y = 90 }, .style = body, .count = 2, .length = 40, .pitch = 6 });
    const b = try m.addTracks(.{ .panel = p }, .{ .name = "B", .origin = .{ .x = 50, .y = 90 }, .style = body, .count = 2, .length = 40, .pitch = 6 });
    _ = try m.insertText(.{ .panel = p }, a, .{ .index = 0 }, "words", body);
    try m.joinTracks(.{ .panel = p }, a, b);
    const c = try m.copyPanel(p);
    // The copy's two tracks run through one new flow holding a copy.
    try std.testing.expectEqual(2, m.flows.items.len);
    try std.testing.expect(m.trackFlow(.{ .panel = c }, a) != m.trackFlow(.{ .panel = p }, a));
    try std.testing.expectEqual(m.trackFlow(.{ .panel = c }, a), m.trackFlow(.{ .panel = c }, b));
    try std.testing.expectEqualStrings("words", m.flowItems(.{ .panel = c }, a)[0].what.run.content);
    // A flow on two panels: removing one leaves it on the other.
    const k = try m.addTracks(.{ .panel = q }, .{ .name = "K", .origin = .{ .x = 0, .y = 90 }, .style = body, .count = 2, .length = 40, .pitch = 6 });
    try m.threadTracks(.{ .panel = p }, b, .{ .panel = q }, k);
    m.removePanel(c);
    m.removePanel(p);
    // q is now panel 0: the flow runs through K alone, its text kept; the
    // copy's flow, its tracks gone, keeps its text unplaced.
    try std.testing.expectEqual(2, m.flows.items.len);
    try std.testing.expectEqualStrings("words", m.ownItems(.{ .panel = 0 }, k)[0].what.run.content);
    // Its last track gone, that text stays too, unplaced.
    m.removePanel(0);
    try std.testing.expectEqual(2, m.flows.items.len);
    for (m.flows.items) |f| {
        try std.testing.expectEqual(0, f.trackCount());
        try std.testing.expectEqual(1, f.items.items.len);
    }
}

test "flows: tracks assigned, moved within, detached; flows added, renamed, removed" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("page", 300, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const a = try m.addTracks(.{ .panel = p }, .{ .name = "A", .origin = .{ .x = 0, .y = 90 }, .style = body, .count = 2, .length = 40, .pitch = 6 });
    const b = try m.addTracks(.{ .panel = p }, .{ .name = "B", .origin = .{ .x = 50, .y = 90 }, .style = body, .count = 2, .length = 40, .pitch = 6 });
    const c = try m.addTracks(.{ .panel = p }, .{ .name = "C", .origin = .{ .x = 100, .y = 90 }, .style = body, .count = 2, .length = 40, .pitch = 6 });
    _ = try m.insertText(.{ .panel = p }, a, .{ .index = 0 }, "story", body);
    const story = m.trackFlow(.{ .panel = p }, a).?.id;
    try m.renameFlow(story, "Story");
    // B and C into A's flow: their own empty flows go.
    try m.assignTrack(.{ .panel = p }, b, story, null);
    try m.assignTrack(.{ .panel = p }, c, story, null);
    try std.testing.expectEqual(1, m.flows.items.len);
    try std.testing.expectEqual(c, m.threadAfter(.{ .panel = p }, b).?.region);
    // C moved to the front: the content starts there now.
    try m.assignTrack(.{ .panel = p }, c, story, 0);
    try std.testing.expectEqual(c, m.threadHead(.{ .panel = p }, a).region);
    try std.testing.expectEqual(1, m.ownItems(.{ .panel = p }, c).len);
    try std.testing.expectEqual(0, m.ownItems(.{ .panel = p }, a).len);
    // An unplaced flow, and a track given to it: Story keeps its content.
    const notes = try m.addFlow("Notes");
    try std.testing.expectEqual(0, m.flows.items[m.flowIndex(notes).?].trackCount());
    try m.assignTrack(.{ .panel = p }, a, notes, null);
    try std.testing.expectEqualStrings("Notes", m.trackFlow(.{ .panel = p }, a).?.name);
    try std.testing.expectEqualStrings("Story", m.trackFlow(.{ .panel = p }, c).?.name);
    // Detaching every Story track leaves it unplaced, its text kept.
    try m.detachTrack(.{ .panel = p }, c);
    try m.detachTrack(.{ .panel = p }, b);
    const si = m.flowIndex(story).?;
    try std.testing.expectEqual(0, m.flows.items[si].trackCount());
    try std.testing.expectEqual(1, m.flows.items[si].items.items.len);
    // A track alone in an empty flow has nothing to detach from.
    try std.testing.expectError(error.BadJoin, m.detachTrack(.{ .panel = p }, b));
    // Removing Notes gives A an empty flow of its own; Story removed, gone.
    try m.removeFlow(notes);
    try std.testing.expect(m.trackFlow(.{ .panel = p }, a).?.id != notes);
    try m.removeFlow(story);
    try std.testing.expect(m.flowIndex(story) == null);
}

test "flows: a flow's tracks run one way" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("page", 300, 100);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const a = try m.addTracks(.{ .panel = p }, .{ .name = "A", .origin = .{ .x = 0, .y = 90 }, .style = body, .count = 2, .length = 40, .pitch = 6 });
    const col = try m.addTracks(.{ .panel = p }, .{ .name = "Col", .origin = .{ .x = 50, .y = 90 }, .major = .column, .style = body, .count = 2, .length = 40, .pitch = 6 });
    try std.testing.expectError(error.BadJoin, m.assignTrack(.{ .panel = p }, col, m.trackFlow(.{ .panel = p }, a).?.id, null));
}

/// A two-key keypad with a gold legend beside one key on a plate grid
/// linked to the keys' (as the HP-15C is built), for the sheet tests.
const SheetFixture = struct {
    keys_grid: ObjectId,
    a: TileId,
    b: TileId,
    gold: TileId,

    fn make(m: *Model) !SheetFixture {
        _ = try m.startCanvas(.mm);
        const plate = try m.addPanel("Plate", 60, 30);
        const keys = try m.addPanel("Keys", 60, 30);
        const key = try m.addPrototype("key", .{ .tracks = &.{ .{ .name = "top" }, .{ .name = "g" } } });
        const goldp = try m.addPrototype("gold", .{ .tracks = &.{.{ .name = "f" }} });
        const pg = try m.addGrid(.{ .panel = plate }, .{ .x = 10, .y = 20 }, .{ .cols = 2, .rows = 1, .pitch_x = 12, .pitch_y = 12 });
        const golds = try m.addStamp(.{ .panel = plate }, pg, .{ .name = "Gold", .prototype = goldp, .w = 8, .h = 3 });
        const kg = try m.addLinkedGrid(.{ .panel = keys }, .{ .x = 10, .y = 20 }, m.panels.items[plate].grids.items[pg].id);
        const caps = try m.addStamp(.{ .panel = keys }, kg, .{ .name = "Keys", .prototype = key, .w = 8, .h = 8 });
        const a = try m.addInstance(.{ .panel = keys }, kg, caps, 0, 0);
        const b = try m.addInstance(.{ .panel = keys }, kg, caps, 1, 0);
        const gold = try m.addInstance(.{ .panel = plate }, pg, golds, 1, 0);
        try m.renameTile(a, "SIN");
        try m.renameTile(b, "COS");
        try m.setTileTrackText(a, m.tileTrackNamed(a, "top").?, "SIN");
        try m.setTileTrackText(b, m.tileTrackNamed(b, "top").?, "COS");
        try m.setTileTrackText(gold, m.tileTrackNamed(gold, "f").?, "ACOS");
        return .{ .keys_grid = m.panels.items[keys].grids.items[kg].id, .a = a, .b = b, .gold = gold };
    }
};

fn slotText(m: *const Model, t: TileId, slot: []const u8) ![]u8 {
    return m.tileTrackText(std.testing.allocator, t, m.tileTrackNamed(t, slot).?);
}

test "a sheet made from a keypad holds what its keys and the legends beside them show" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const fx = try SheetFixture.make(&m);
    const id = try m.makeSheet("Legends", fx.keys_grid);
    const sh = m.sheets.items[m.sheetIndex(id).?];
    // Columns: the keys' slots, then the plate legend's.
    try std.testing.expectEqual(3, sh.columnCount());
    try std.testing.expectEqualStrings("top", sh.title(0));
    try std.testing.expectEqualStrings("f", sh.title(2));
    try std.testing.expectEqual(2, sh.dataRows().len);
    try std.testing.expectEqualStrings("SIN", sh.key(0));
    try std.testing.expectEqualStrings("COS", sh.dataCell(1, 0));
    try std.testing.expectEqualStrings("ACOS", sh.dataCell(1, 2));
    try std.testing.expectEqualStrings("", sh.dataCell(0, 2));
}

test "a legend sheet made bindings: its cells still drive the keys, typing edits them" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const fx = try SheetFixture.make(&m);
    const id = try m.makeSheet("Legends", fx.keys_grid);
    // top and g on each key; f on the gold legend beside COS (and none
    // beside SIN).
    try std.testing.expectEqual(@as(usize, 5), try m.legendToBindings(id));
    const si = m.sheetIndex(id).?;
    try std.testing.expect(m.sheets.items[si].data);
    try std.testing.expectEqualStrings("=Legends.D3", m.bindings.items[m.bindingOf(.{ .tile_slot = .{ .tile = fx.gold, .track = m.tileTrackNamed(fx.gold, "f").? } }).?].formula.source);
    const t0 = try slotText(&m, fx.gold, "f");
    defer std.testing.allocator.free(t0);
    try std.testing.expectEqualStrings("ACOS", t0);
    try m.applySheetBlock(id, &.{.{ .cell = .{ .row = 2, .col = 1, .text = "cos" } }});
    const t1 = try slotText(&m, fx.b, "top");
    defer std.testing.allocator.free(t1);
    try std.testing.expectEqualStrings("cos", t1);
    try m.setTileTrackText(fx.a, m.tileTrackNamed(fx.a, "g").?, "ASIN");
    try std.testing.expectEqualStrings("ASIN", m.sheets.items[si].gridCell(1, 2));
    // A row inserted above: the bindings follow their cells.
    try m.applySheetBlock(id, &.{.{ .insert_row = .{ .at = 0, .name = "X" } }});
    const t2 = try slotText(&m, fx.a, "g");
    defer std.testing.allocator.free(t2);
    try std.testing.expectEqualStrings("ASIN", t2);
    try std.testing.expectEqualStrings("=Legends.C3", m.bindings.items[m.bindingOf(.{ .tile_slot = .{ .tile = fx.a, .track = m.tileTrackNamed(fx.a, "g").? } }).?].formula.source);
}

test "the sheet drives the slots: a cell sets them, an edit on the key sets the cell" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const fx = try SheetFixture.make(&m);
    const id = try m.makeSheet("Legends", fx.keys_grid);
    // A cell: the key's slot, and the gold legend beside it.
    try m.setSheetCell(id, 1, 1, "cos");
    try m.setSheetCell(id, 1, 3, "cos^{-1}");
    const t1 = try slotText(&m, fx.b, "top");
    defer std.testing.allocator.free(t1);
    try std.testing.expectEqualStrings("cos", t1);
    const t2 = try slotText(&m, fx.gold, "f");
    defer std.testing.allocator.free(t2);
    try std.testing.expectEqualStrings("cos^{-1}", t2);
    // On the key: the cell changes, and so the slot.
    try m.setTileTrackText(fx.a, m.tileTrackNamed(fx.a, "g").?, "ASIN");
    const si = m.sheetIndex(id).?;
    try std.testing.expectEqualStrings("ASIN", m.sheets.items[si].dataCell(0, 1));
    const t3 = try slotText(&m, fx.a, "g");
    defer std.testing.allocator.free(t3);
    try std.testing.expectEqualStrings("ASIN", t3);
    // The name column renames the key.
    try m.setSheetCell(id, 0, 0, "sin");
    try std.testing.expectEqualStrings("sin", m.tileConst(fx.a).designator);
    try std.testing.expectError(error.DuplicateDesignator, m.setSheetCell(id, 0, 0, "COS"));
    // Renamed on the key: the row follows it, held by its ID, and still
    // drives it.
    try m.renameTile(fx.a, "SINE");
    try m.syncSheets();
    try std.testing.expectEqualStrings("SINE", m.sheets.items[si].key(0));
    try m.setSheetCell(id, 0, 1, "asin");
    const t4 = try slotText(&m, fx.a, "top");
    defer std.testing.allocator.free(t4);
    try std.testing.expectEqualStrings("asin", t4);
    // A column removed: its slots keep what they show, no longer driven.
    try m.removeSheetColumn(id, 0);
    try m.setTileTrackText(fx.b, m.tileTrackNamed(fx.b, "top").?, "own");
    try std.testing.expectEqualStrings("ASIN", m.sheets.items[si].dataCell(0, 0));
}

test "tiles are numbered by their place in a grid, and a slot reads its cell by that number" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const plate = try m.addPanel("Plate", 60, 30);
    const ws = try m.addWorksheet("Labels", 3, 4);
    // Labels in B2 down; C2 across.
    try m.applySheetBlock(ws, &.{
        .{ .cell = .{ .row = 1, .col = 1, .text = "one" } },
        .{ .cell = .{ .row = 2, .col = 1, .text = "two" } },
        .{ .cell = .{ .row = 3, .col = 1, .text = "three" } },
        .{ .cell = .{ .row = 1, .col = 2, .text = "x" } },
        .{ .cell = .{ .row = 1, .col = 3, .text = "y" } },
    });
    const p = try m.addPrototype("cap", .{ .tracks = &.{
        .{ .name = "down", .sequence = .{ .sheet = ws, .row = 1, .col = 1 } },
        .{ .name = "across", .sequence = .{ .sheet = ws, .row = 1, .col = 2, .advance = .right } },
    } });
    const g = try m.addGrid(.{ .panel = plate }, .{ .x = 10, .y = 10 }, .{ .cols = 2, .rows = 2, .pitch_x = 12, .pitch_y = 12 });
    const st = try m.addStamp(.{ .panel = plate }, g, .{ .name = "Caps", .prototype = p, .w = 8, .h = 8 });
    // Placed out of order: numbered by place (rows, then columns).
    const c = try m.addInstance(.{ .panel = plate }, g, st, 0, 1);
    const a = try m.addInstance(.{ .panel = plate }, g, st, 0, 0);
    const b = try m.addInstance(.{ .panel = plate }, g, st, 1, 0);
    try m.syncSheets();
    try std.testing.expectEqual(@as(u32, 1), m.tileSequence(a).?.n);
    try std.testing.expectEqual(@as(u32, 2), m.tileSequence(b).?.n);
    try std.testing.expectEqual(@as(u32, 3), m.tileSequence(c).?.n);
    inline for (.{ .{ a, "one", "x" }, .{ b, "two", "y" }, .{ c, "three", "" } }) |want| {
        const d = try slotText(&m, want[0], "down");
        defer std.testing.allocator.free(d);
        try std.testing.expectEqualStrings(want[1], d);
        const r = try slotText(&m, want[0], "across");
        defer std.testing.allocator.free(r);
        try std.testing.expectEqualStrings(want[2], r);
    }
    // Typed on the tile: its cell takes it.
    try m.setTileTrackText(b, m.tileTrackNamed(b, "down").?, "TWO");
    try std.testing.expectEqualStrings("TWO", m.sheets.items[m.sheetIndex(ws).?].gridCell(2, 1));
    // A cell's formula: its result.
    try m.applySheetBlock(ws, &.{.{ .cell = .{ .row = 3, .col = 1, .text = "=1+2" } }});
    const f = try slotText(&m, c, "down");
    defer std.testing.allocator.free(f);
    try std.testing.expectEqualStrings("3", f);
    // A track: in its content's order, a blank taking no number.
    const ri = try m.addRegion(.{ .panel = plate }, "Row1", .{ .w = 4, .h = 1, .pitch = 10, .kind = .track, .prototype = p }, .{ .x = 5, .y = 28 });
    const t1 = try m.insertTile(.{ .panel = plate }, ri, 0, p, 1);
    _ = try m.insertTile(.{ .panel = plate }, ri, 1, try m.blankPrototype(), 1);
    const t2 = try m.insertTile(.{ .panel = plate }, ri, 2, p, 1);
    try m.syncSheets();
    try std.testing.expectEqual(@as(u32, 1), m.tileSequence(t1).?.n);
    try std.testing.expectEqual(@as(u32, 2), m.tileSequence(t2).?.n);
    const r2 = try slotText(&m, t2, "down");
    defer std.testing.allocator.free(r2);
    try std.testing.expectEqualStrings("TWO", r2);
}

test "a sheet's problems: rows naming no key, columns no key has" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const fx = try SheetFixture.make(&m);
    const id = try m.addSheet("Legends", fx.keys_grid, &.{ "top", "nothing" });
    try m.addSheetRow(id, null, "SIN");
    try m.addSheetRow(id, null, "TAN");
    var rows: std.ArrayList(usize) = .empty;
    defer rows.deinit(std.testing.allocator);
    var cols: std.ArrayList(usize) = .empty;
    defer cols.deinit(std.testing.allocator);
    try m.sheetProblems(std.testing.allocator, id, &rows, &cols);
    try std.testing.expectEqualSlices(usize, &.{1}, rows.items);
    try std.testing.expectEqualSlices(usize, &.{1}, cols.items);
    // A row for a key the sheet drives: its empty cell empties the slot.
    const t = try slotText(&m, fx.a, "top");
    defer std.testing.allocator.free(t);
    try std.testing.expectEqualStrings("", t);
}

test "a panel sized and a track moved and sized by typing, each undoable" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("P", 100, 50);
    try m.setPanelSize(p, 448.63, 143.83);
    try std.testing.expectEqual(448.63, m.panels.items[p].w);
    try std.testing.expectError(error.BadSize, m.setPanelSize(p, 0, 10));
    const st = try m.addStyle("s", .{});
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "keys", .origin = .{ .x = 3, .y = 4 }, .style = st, .count = 2, .length = 10, .pitch = 5 });
    try m.moveRegion(.{ .panel = p }, r, .{ .x = 10, .y = 133.83 });
    try m.setRegionSize(.{ .panel = p }, r, 22.5, 6.5);
    const reg = m.panels.items[p].regions.items[r];
    try std.testing.expectEqual(10, m.posOf(reg).x);
    try std.testing.expectEqual(22.5, reg.w);
    try std.testing.expectEqual(6.5, reg.h);
}

test "a panel's keys named in order across its tracks, one flow each, as one flow would be" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("P", 200, 80);
    const key = try m.addPrototype("key", .{ .unit = 19.05 });
    const r1 = try m.addTracks(.{ .panel = p }, .{ .name = "Row1", .origin = .{ .x = 5, .y = 60 }, .prototype = key, .count = 1, .length = 8, .pitch = 19.05 });
    const r2 = try m.addTracks(.{ .panel = p }, .{ .name = "Row2", .origin = .{ .x = 5, .y = 40 }, .prototype = key, .count = 1, .length = 8, .pitch = 19.05 });
    try std.testing.expect(m.trackFlow(.{ .panel = p }, r1).?.id != m.trackFlow(.{ .panel = p }, r2).?.id);
    for (0..3) |k| _ = try m.insertTile(.{ .panel = p }, r1, k, key, 1);
    for (0..2) |k| _ = try m.insertTile(.{ .panel = p }, r2, k, key, 1);
    try std.testing.expectEqual(@as(usize, 5), try m.nameKeysInPanel(.{ .panel = p }, "K"));
    try std.testing.expectEqualStrings("K3", m.tileConst(m.flowItems(.{ .panel = p }, r1)[2].tileOf().?).designator);
    try std.testing.expectEqualStrings("K4", m.tileConst(m.flowItems(.{ .panel = p }, r2)[0].tileOf().?).designator);
    try std.testing.expectEqualStrings("K5", m.tileConst(m.flowItems(.{ .panel = p }, r2)[1].tileOf().?).designator);
}

test "a track renamed, its keys named in order, a gap set before one" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.addPanel("P", 200, 50);
    const key = try m.addPrototype("key", .{ .unit = 19.05 });
    const r = try m.addTracks(.{ .panel = p }, .{ .name = "Tracks 1", .origin = .{ .x = 5, .y = 40 }, .prototype = key, .count = 1, .length = 8, .pitch = 19.05 });
    for (0..3) |k| _ = try m.insertTile(.{ .panel = p }, r, k, key, 1);
    try m.renameRegion(.{ .panel = p }, r, "keys");
    try std.testing.expectEqualStrings("keys", m.nameOf(m.panels.items[p].regions.items[r]));
    try std.testing.expectEqual(@as(usize, 3), try m.nameKeysInOrder(.{ .panel = p }, r, "K"));
    try std.testing.expectEqualStrings("K2", m.tileConst(m.flowItems(.{ .panel = p }, r)[1].tileOf().?).designator);
    try m.setItemGap(.{ .panel = p }, r, 2, 0.25);
    try std.testing.expectEqual(0.25, m.flowItems(.{ .panel = p }, r)[2].gap);
    // A name another key has elsewhere: refused, nothing renamed.
    const other = try m.addTile(.{ .designator = "Q1", .prototype = key });
    _ = other;
    try std.testing.expectError(error.DuplicateDesignator, m.nameKeysInOrder(.{ .panel = p }, r, "Q"));
    try std.testing.expectEqualStrings("K1", m.tileConst(m.flowItems(.{ .panel = p }, r)[0].tileOf().?).designator);
}

test "shaped containers: drawn on a canvas, sized by parameters, promoted; a plain panel is a promoted rectangle; margins offset the outline" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const ci = try m.startCanvas(.mm);
    // A circle: its outline its own construction's, not a panel yet.
    const c = try m.addShape(ci, .none, .circle, .{ .x0 = 10, .y0 = 10, .x1 = 50, .y1 = 50 }, 0);
    const cp = m.panels.items[c];
    try std.testing.expect(!cp.promoted and cp.edge != null and cp.construction != null);
    try std.testing.expectApproxEqAbs(@as(f64, 40), cp.w, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f64, 10), m.posOf(cp).x, 1e-6);
    // Its radius set: centred where it was.
    try m.setShapeParam(c, "r", 10);
    try std.testing.expectApproxEqAbs(@as(f64, 20), m.panels.items[c].w, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f64, 20), m.posOf(m.panels.items[c]).x, 1e-6);
    // Its ink area: the circle moved in by its margins (2 mm): 16 across.
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();
    const ink = try m.inkRegion(scratch.allocator(), c, 0.01);
    const ib = ink.bounds();
    try std.testing.expectApproxEqAbs(@as(f64, 16), ib.width(), 0.05);
    try std.testing.expectApproxEqAbs(@as(f64, 2), ib.x0, 0.05);
    // Promoted, its default name a panel's.
    try m.setPanelPromoted(c, true);
    try std.testing.expect(m.panels.items[c].promoted);
    try std.testing.expectEqualStrings("Panel1", m.nameOf(m.panels.items[c]));
    // A plain w x h panel: a promoted rectangle, its box its outline (no
    // edge); its width a parameter, grown from its bottom-left corner.
    const p = try m.placePanel("Plate", .{ .w = 60, .h = 30 }, .{ .x = 100, .y = 0 });
    try std.testing.expect(m.panels.items[p].construction != null and m.panels.items[p].edge == null);
    try m.setPanelSize(p, 80, 30);
    try std.testing.expectEqual(@as(f64, 80), m.panels.items[p].w);
    try std.testing.expectEqual(@as(f64, 100), m.posOf(m.panels.items[p]).x);
    try std.testing.expect(m.panels.items[p].edge == null);
    // Moved, its construction goes with it.
    try m.movePanel(p, .{ .x = 110, .y = 5 });
    try m.setShapeParam(p, "h", 40);
    try std.testing.expectEqual(@as(f64, 110), m.posOf(m.panels.items[p]).x);
    try std.testing.expectEqual(@as(f64, 5), m.posOf(m.panels.items[p]).y);
}

test "construction lines: added named, clipped to a box, set by their locks, removed" {
    const testing = std.testing;
    var m: Model = .init(testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const g0 = try m.addGuide(0, .{ .x = 0, .y = 0 }, 45);
    const g1 = try m.addGuide(0, .{ .x = 5, .y = 1 }, 0);
    const gs = m.spaces.items[0].guides.items;
    try testing.expectEqualStrings("Guide1", m.nameOf(gs[g0]));
    try testing.expectEqualStrings("Guide2", m.nameOf(gs[g1]));
    // The 45° line through the origin crosses a 10 mm box corner to corner.
    const seg = gs[g0].clip(m.posOf(gs[g0]), .{ .x0 = 0, .y0 = 0, .x1 = 10, .y1 = 10 }).?;
    try testing.expectApproxEqAbs(0, seg[0].x, 1e-9);
    try testing.expectApproxEqAbs(10, seg[1].y, 1e-9);
    // A horizontal one at y 1 misses a box above it.
    try testing.expect(gs[g1].clip(m.posOf(gs[g1]), .{ .x0 = 0, .y0 = 2, .x1 = 10, .y1 = 10 }) == null);
    try testing.expectApproxEqAbs(1, gs[g1].distance(m.posOf(gs[g1]), .{ .x = 100, .y = 2 }), 1e-9);
    // Locked vertical: its angle is 90 whatever is given.
    try m.setGuide(0, g1, .{ .x = 5, .y = 1 }, 30, .vertical);
    try testing.expectEqual(@as(f64, 90), m.spaces.items[0].guides.items[g1].angle);
    try testing.expectApproxEqAbs(135, lineAngle(.{ .x = 0, .y = 0 }, .{ .x = -1, .y = 1 }), 1e-9);
    try m.removeGuide(0, g0);
    try testing.expectEqual(1, m.spaces.items[0].guides.items.len);
}

test "a sketch's area filled: a hatch inside a circle, an enclosed circle left out or filled" {
    const gpa = std.testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketch(0, "Disc", .{ .x = 0, .y = 0 });
    const outer = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10, .construction = true } });
    _ = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 5, .construction = true } });
    // Solid, the inner circle a hole: the ring's area.
    _ = try m.addFillStyle("Solid", .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .pattern = .solid });
    try m.setFill(si, &.{outer}, false, true);
    const fi = m.sketchFigure(m.sketches.items[si].id).?;
    const area = struct {
        fn f(fig: figure_.Figure) f64 {
            var t: f64 = 0;
            for (fig.paths) |p| for (p.subpaths) |sp| {
                t += (geom.Wire{ .segments = sp.segments }).signedArea();
            };
            return @abs(t);
        }
    }.f;
    const ring = std.math.pi * (100.0 - 25.0);
    try std.testing.expectApproxEqRel(ring, area(m.figures.items[fi]), 1e-3);
    // Enclosed paths filled: the whole disc.
    try m.setFill(si, &.{outer}, true, true);
    try std.testing.expectEqual(@as(usize, 1), m.figures.items[fi].fills.len);
    try std.testing.expectApproxEqRel(std.math.pi * 100.0, area(m.figures.items[fi]), 1e-3);
    // A hatch (lines 0.25 of their spacing wide): about a quarter of it.
    const h = try m.addFillStyle("Hatch", .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .pattern = .{ .hatch = .{ .spacing = 1, .width = 0.25 } } });
    try m.setCurrentFill(h);
    try m.setFill(si, &.{outer}, true, true);
    try std.testing.expectApproxEqRel(std.math.pi * 25.0, area(m.figures.items[fi]), 0.03);
    // An open boundary is refused.
    const seg = try m.editSketch(si, .{ .segment = .{ .a = .{ .x = 20, .y = 0 }, .b = .{ .x = 30, .y = 0 } } });
    try std.testing.expectError(error.NotEnclosed, m.setFill(si, &.{seg}, false, true));
    // Off.
    try m.setFill(si, &.{outer}, false, false);
    try std.testing.expectEqual(@as(usize, 0), m.figures.items[fi].fills.len);
}

test "a sketch's draft reaches its drawing only when accepted; discarded, it goes back" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketch(0, "Drawn", .{ .x = 0, .y = 0 });
    const g = try m.editSketch(si, .{ .segment = .{ .a = .{ .x = 0, .y = 0 }, .b = .{ .x = 10, .y = 0 } } });
    try m.setInk(si, g, true);
    const fi = m.sketchFigure(m.sketches.items[si].id).?;
    const end = struct {
        fn x(paths: []const figure_.Path) f64 {
            return paths[0].subpaths[0].segments[0].end().x;
        }
    }.x;
    try std.testing.expectApproxEqAbs(10, end(m.figures.items[fi].paths), 1e-9);
    // A draft: the line made longer shows in the draft's paths only.
    _ = try m.editSketchDraft(si, .{ .drag = .{ .p = .{ .geom = g, .role = .end }, .to = .{ .x = 20, .y = 0 } } });
    try std.testing.expect(m.sketches.items[si].accepted != null);
    try std.testing.expectApproxEqAbs(10, end(m.figures.items[fi].paths), 1e-9);
    try std.testing.expectApproxEqAbs(20, end(m.figures.items[fi].draft), 1e-9);
    // Accepted: the drawing follows.
    try m.acceptSketch(si);
    try std.testing.expect(m.sketches.items[si].accepted == null);
    try std.testing.expectApproxEqAbs(20, end(m.figures.items[fi].paths), 1e-9);
    // Another draft, discarded: back to 20.
    _ = try m.editSketchDraft(si, .{ .drag = .{ .p = .{ .geom = g, .role = .end }, .to = .{ .x = 30, .y = 0 } } });
    try m.discardSketchDraft(si);
    try std.testing.expectApproxEqAbs(20, end(m.figures.items[fi].paths), 1e-9);
    try std.testing.expectApproxEqAbs(20, (try m.sketches.items[si].sketch.point(.{ .geom = g, .role = .end })).x, 1e-9);
}

test "a sketch in its own space: made there, then inserted on the canvas as a panel" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Plate");
    const home = m.homeOf(m.sketches.items[si].id).?;
    try std.testing.expect(m.isHome(home) and !m.isHome(0));
    try std.testing.expectEqual(1, m.spaces.items[home].sketch_views.items.len);
    // Asked again, the same space.
    try std.testing.expectEqual(home, try m.homeSpace(si));
    try std.testing.expectEqual(2, m.spaces.items.len);
    _ = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } });
    const p = try m.insertSketchPanel(0, si, .{ .x = 50, .y = 50 });
    try std.testing.expectEqual(m.spaces.items[0].id, m.panels.items[p].space);
    try std.testing.expectApproxEqAbs(20, m.panels.items[p].w, 1e-6);
    // Its own space keeps its view.
    try std.testing.expectEqual(1, m.spaces.items[home].sketch_views.items.len);
}

test "a sketch's caption shows in its panel: at its leader's end, with the base text, following both" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Dial");
    const home = m.homeOf(m.sketches.items[si].id).?;
    const g = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } });
    const style = try m.addStyle("Label", .{ .cap_height = 3 });
    const view = m.spaces.items[home].sketch_views.items[0].id;
    const cap = try m.addCaption(view, .{ .curve = g }, style, 4, 30);
    _ = try m.insertText(cap.parent, cap.region, .{ .index = 0 }, "Volume", style);
    const p = try m.insertSketchPanel(0, si, .{ .x = 50, .y = 50 });
    try m.syncCaptions();
    const sc = m.sketches.items[si].captions.items[0];
    var found: ?usize = null;
    for (m.panels.items[p].regions.items, 0..) |r, k| {
        if (r.caption == sc.id) found = k;
    }
    const k = found orelse return error.TestUnexpectedResult;
    const r = m.panels.items[p].regions.items[k];
    // At the leader's end (the sketch's 0,0 at 50,50).
    const e = try m.sketches.items[si].sketch.point(sc.end);
    try std.testing.expectApproxEqAbs(50 + e.x - m.posOf(m.panels.items[p]).x, m.posOf(r).x, 1e-6);
    // The base text.
    const f = m.trackFlow(.{ .panel = p }, k).?;
    try std.testing.expectEqual(1, f.items.items.len);
    // The base text changed: the panel's follows; synced again, nothing new.
    _ = try m.insertText(cap.parent, cap.region, .{ .index = 1 }, "\nLevel", style);
    try m.syncCaptions();
    const nb = m.trackFlow(cap.parent, cap.region).?.items.items.len;
    try std.testing.expectEqual(nb, m.trackFlow(.{ .panel = p }, k).?.items.items.len);
    const rev = m.revision;
    try m.syncCaptions();
    try std.testing.expectEqual(rev, m.revision);
    // Edited in place: its own text, the base's changes no longer reach it.
    _ = try m.insertText(.{ .panel = p }, k, .{ .index = 0 }, "Lautstärke ", style);
    try m.syncCaptions();
    const own = m.trackFlow(.{ .panel = p }, k).?.items.items.len;
    try std.testing.expect(m.panels.items[p].regions.items[k].caption_own);
    _ = try m.insertText(cap.parent, cap.region, .{ .index = 0 }, "Master ", style);
    try m.syncCaptions();
    try std.testing.expectEqual(own, m.trackFlow(.{ .panel = p }, k).?.items.items.len);
    // Emptied, it follows the base again.
    m.flows.items[m.trackFlowIndex(.{ .panel = p }, k).?].items.clearRetainingCapacity();
    try m.syncCaptions();
    try std.testing.expect(!m.panels.items[p].regions.items[k].caption_own);
    try std.testing.expectEqual(m.trackFlow(cap.parent, cap.region).?.items.items.len, m.trackFlow(.{ .panel = p }, k).?.items.items.len);
    try std.testing.expectEqual(1, blk: {
        var n: usize = 0;
        for (m.panels.items[p].regions.items) |x| {
            if (x.caption == sc.id) n += 1;
        }
        break :blk n;
    });
}

test "a caption's text and its leader's end are one system: either moved, the other follows" {
    const constrain = @import("constrain.zig");
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Dial");
    const home = m.homeOf(m.sketches.items[si].id).?;
    const g = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } });
    const style = try m.addStyle("Label", .{ .cap_height = 3 });
    const view = m.spaces.items[home].sketch_views.items[0].id;
    const cap = try m.addCaption(view, .{ .curve = g }, style, 4, 30);
    try constrain.solve(&m, std.testing.allocator, null);
    const sc = m.sketches.items[si].captions.items[0];
    const at = m.posOf(m.spaces.items[home].sketch_views.items[0]);
    // Free to move: the leader follows.
    const fr = try constrain.freedom(std.testing.allocator, &m, m.regionsIn(cap.parent)[cap.region].id);
    try std.testing.expect(fr.x and fr.y);
    // The text moved up and right: the leader's end is at its left side.
    var r = m.regionsIn(cap.parent)[cap.region];
    try m.moveRegion(cap.parent, cap.region, .{ .x = m.posOf(r).x + 6, .y = m.posOf(r).y + 5 });
    try constrain.solve(&m, std.testing.allocator, null);
    r = m.regionsIn(cap.parent)[cap.region];
    var e = try m.sketches.items[si].sketch.point(sc.end);
    try std.testing.expectApproxEqAbs(r.softArea(m.posOf(r)).x0, at.x + e.x, 1e-6);
    try std.testing.expectApproxEqAbs((r.softArea(m.posOf(r)).y0 + r.softArea(m.posOf(r)).y1) / 2, at.y + e.y, 1e-6);
    // The leader still starts on the circle.
    const c = m.sketches.items[si].sketch.connectors.items[sc.connector];
    const st = try m.sketches.items[si].sketch.point(.{ .geom = c.start });
    try std.testing.expectApproxEqAbs(10, std.math.hypot(st.x, st.y), 1e-6);
    // The leader's end moved in the sketch: the text follows it.
    _ = try sketch_.connector.moveEndTo(&m.sketches.items[si].sketch, std.testing.allocator, sc.connector, .{ .x = e.x + 3, .y = e.y + 2 });
    try constrain.solve(&m, std.testing.allocator, null);
    e = try m.sketches.items[si].sketch.point(sc.end);
    r = m.regionsIn(cap.parent)[cap.region];
    try std.testing.expectApproxEqAbs(r.softArea(m.posOf(r)).x0, at.x + e.x, 1e-6);
}

test "a caption's leader is a connection: drawn in its style, an arrow at the start, converted to a Dubins path in place" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Dial");
    const home = m.homeOf(m.sketches.items[si].id).?;
    const g = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } });
    const style = try m.addStyle("Label", .{ .cap_height = 3 });
    const view = m.spaces.items[home].sketch_views.items[0].id;
    _ = try m.addCaption(view, .{ .curve = g }, style, 4, 30);
    const sid = m.sketches.items[si].id;
    const sc = m.sketches.items[si].captions.items[0];
    const fi = m.sketchFigure(sid).?;
    const Count = struct {
        fn of(ps: []const figure_.Path) [2]usize {
            var n = [2]usize{ 0, 0 };
            for (ps) |x| {
                if (x.fill != null) n[0] += 1;
                if (x.stroke != null) n[1] += 1;
            }
            return n;
        }
    };
    // Drawn where the sketch is edited (its draft) and once accepted.
    const draft = Count.of(if (m.figures.items[fi].draft.len > 0) m.figures.items[fi].draft else m.figures.items[fi].paths);
    try std.testing.expectEqual(1, draft[0]);
    try std.testing.expectEqual(1, draft[1]);
    const e0 = try m.sketches.items[si].sketch.point(sc.end);
    try m.setConnectorKind(sid, sc.connector, .dubins);
    const sk = &m.sketches.items[si].sketch;
    try std.testing.expectEqual(.dubins, sk.connectors.items[sc.connector].kind);
    const e1 = try sk.point(sc.end);
    try std.testing.expectApproxEqAbs(e0.x, e1.x, 1e-6);
    try std.testing.expectApproxEqAbs(e0.y, e1.y, 1e-6);
    // A dot at the end too.
    var cs = m.connector_styles.items[0];
    cs.end = .dot;
    try m.setConnectorStyle(cs);
    const both = Count.of(if (m.figures.items[fi].draft.len > 0) m.figures.items[fi].draft else m.figures.items[fi].paths);
    try std.testing.expectEqual(2, both[0]);
    // No stroke style: annotation, not drawn.
    cs.stroke = .none;
    try m.setConnectorStyle(cs);
    const none = Count.of(if (m.figures.items[fi].draft.len > 0) m.figures.items[fi].draft else m.figures.items[fi].paths);
    try std.testing.expectEqual(0, none[0] + none[1]);
    // A free connection, made to reach the caption's end: in the style.
    const sk2 = &m.sketches.items[si].sketch;
    const k = try m.addConnection(sid, .{ .free = .{ .at = .{ .x = -20, .y = -5 } } }, sc.end, .segments);
    try std.testing.expectEqual(.dubins, m.sketches.items[si].sketch.connectors.items[k].kind);
    try m.setConnectorShape(sid, k, 3, 0.5);
    try std.testing.expectEqual(3, sk2.connectors.items[k].radius);
}

test "a text sheet: a caption's text by its name, default and a language, edited in either" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Dial");
    const home = m.homeOf(m.sketches.items[si].id).?;
    const g = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } });
    const style = try m.addStyle("Label", .{ .cap_height = 3 });
    const view = m.spaces.items[home].sketch_views.items[0].id;
    const cap = try m.addCaption(view, .{ .curve = g }, style, 4, 30);
    _ = try m.insertText(cap.parent, cap.region, .{ .index = 0 }, "Volume", style);
    const p = try m.insertSketchPanel(0, si, .{ .x = 50, .y = 50 });
    const id = try m.makeTextSheet("Texts", &.{ "de", "fr" });
    const sh = m.sheets.items[m.sheetIndex(id).?];
    try std.testing.expectEqualStrings("Caption1", sh.key(0));
    try std.testing.expectEqualStrings("Volume", sh.dataCell(0, 0));
    try m.setSheetCell(id, 0, 2, "Lautstärke");
    // German shown: the base and the panel's copy say it.
    try m.setSheetShown(id, 1);
    try m.syncSheets();
    const al = std.testing.allocator;
    const base_text = try Model.itemsText(al, m.trackFlow(cap.parent, cap.region).?.items.items);
    defer al.free(base_text);
    try std.testing.expectEqualStrings("Lautstärke", base_text);
    var k: usize = 0;
    for (m.panels.items[p].regions.items, 0..) |r, ri| {
        if (r.caption != .none) k = ri;
    }
    const copy_text = try Model.itemsText(al, m.trackFlow(.{ .panel = p }, k).?.items.items);
    defer al.free(copy_text);
    try std.testing.expectEqualStrings("Lautstärke", copy_text);
    // French empty: the default.
    try m.setSheetShown(id, 2);
    const fr = try Model.itemsText(al, m.trackFlow(cap.parent, cap.region).?.items.items);
    defer al.free(fr);
    try std.testing.expectEqualStrings("Volume", fr);
    // Typed in the caption: into the cell shown.
    _ = try m.insertText(cap.parent, cap.region, .{ .index = 0 }, "Le ", style);
    try m.syncSheets();
    try std.testing.expectEqualStrings("Le Volume", m.sheets.items[m.sheetIndex(id).?].dataCell(0, 2));
    try std.testing.expectEqualStrings("Volume", m.sheets.items[m.sheetIndex(id).?].dataCell(0, 0));
}

test "a text sheet made bindings: the column shown binds, typing edits its cell" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Dial");
    const home = m.homeOf(m.sketches.items[si].id).?;
    const g = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } });
    const style = try m.addStyle("Label", .{ .cap_height = 3 });
    const view = m.spaces.items[home].sketch_views.items[0].id;
    const cap = try m.addCaption(view, .{ .curve = g }, style, 4, 30);
    _ = try m.insertText(cap.parent, cap.region, .{ .index = 0 }, "Volume", style);
    const p = try m.insertSketchPanel(0, si, .{ .x = 50, .y = 50 });
    const id = try m.makeTextSheet("Texts", &.{ "de", "fr" });
    try m.setSheetCell(id, 0, 2, "Lautstärke");
    try std.testing.expectEqual(@as(usize, 1), try m.textsToBindings(id));
    try std.testing.expectEqualStrings("=Texts.B2", m.bindings.items[0].formula.source);
    const al = std.testing.allocator;
    try m.setSheetShown(id, 1);
    try std.testing.expectEqualStrings("=Texts.C2", m.bindings.items[0].formula.source);
    const de = try Model.itemsText(al, m.trackFlow(cap.parent, cap.region).?.items.items);
    defer al.free(de);
    try std.testing.expectEqualStrings("Lautstärke", de);
    var k: usize = 0;
    for (m.panels.items[p].regions.items, 0..) |r, ri| {
        if (r.caption != .none) k = ri;
    }
    const copy_text = try Model.itemsText(al, m.trackFlow(.{ .panel = p }, k).?.items.items);
    defer al.free(copy_text);
    try std.testing.expectEqualStrings("Lautstärke", copy_text);
    // French empty: the default's cell.
    try m.setSheetShown(id, 2);
    try std.testing.expectEqualStrings("=Texts.B2", m.bindings.items[0].formula.source);
    // Typed in the caption: into the cell bound.
    _ = try m.insertText(cap.parent, cap.region, .{ .index = 0 }, "Le ", style);
    try m.syncSheets();
    try std.testing.expectEqualStrings("Le Volume", m.sheets.items[m.sheetIndex(id).?].dataCell(0, 0));
    const now = try Model.itemsText(al, m.trackFlow(cap.parent, cap.region).?.items.items);
    defer al.free(now);
    try std.testing.expectEqualStrings("Le Volume", now);
}

test "a sheet's rows are linked by ID: renamed on the object or in the sheet, both follow" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Dial");
    const home = m.homeOf(m.sketches.items[si].id).?;
    const g = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } });
    const style = try m.addStyle("Label", .{ .cap_height = 3 });
    const view = m.spaces.items[home].sketch_views.items[0].id;
    const cap = try m.addCaption(view, .{ .curve = g }, style, 4, 30);
    _ = try m.insertText(cap.parent, cap.region, .{ .index = 0 }, "Volume", style);
    _ = try m.insertSketchPanel(0, si, .{ .x = 50, .y = 50 });
    const id = try m.makeTextSheet("Texts", &.{"de"});
    const cid = m.sketches.items[si].captions.items[0].id;
    try std.testing.expectEqual(cid, m.sheets.items[0].dataRows()[0].target);
    // Renamed on the object (its track): the sheet's row follows.
    try m.renameRegion(cap.parent, cap.region, "Knob");
    try m.syncSheets();
    try std.testing.expectEqualStrings("Knob", m.sheets.items[0].key(0));
    try std.testing.expectEqualStrings("Knob", m.sketches.items[si].captions.items[0].name);
    // Renamed in the sheet: the caption and its tracks follow.
    try m.setSheetCell(id, 0, 0, "Gain");
    try std.testing.expectEqualStrings("Gain", m.sketches.items[si].captions.items[0].name);
    try std.testing.expectEqualStrings("Gain", m.nameOf(m.regionsIn(cap.parent)[cap.region]));
    // Still driven: German in the cell, shown.
    try m.setSheetCell(id, 0, 2, "Pegel");
    try m.setSheetShown(id, 1);
    const al = std.testing.allocator;
    const text = try Model.itemsText(al, m.trackFlow(cap.parent, cap.region).?.items.items);
    defer al.free(text);
    try std.testing.expectEqualStrings("Pegel", text);
    // A track of the old name made later does not take the link.
    _ = try m.addTracks(.{ .panel = 0 }, .{ .name = "Knob", .origin = .{ .x = 0, .y = 0 }, .kind = .track, .style = style, .count = 1, .length = 5, .pitch = 4 });
    try m.syncSheets();
    try std.testing.expectEqual(cid, m.sheets.items[0].dataRows()[0].target);
}

test "ink and fills changed in the editor wait for the sketch's update; discarded, they go" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketch(0, "Drawn", .{ .x = 0, .y = 0 });
    const g = try m.editSketch(si, .{ .segment = .{ .a = .{ .x = 0, .y = 0 }, .b = .{ .x = 10, .y = 0 } } });
    const c = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 20, .y = 0 }, .r = 3 } });
    try m.setInkDraft(si, g, true);
    const fi = m.sketchFigure(m.sketches.items[si].id).?;
    // Pending: the editor shows it, the drawing does not have it yet.
    try std.testing.expectEqual(0, m.figures.items[fi].inks.len);
    try std.testing.expectEqual(0, m.figures.items[fi].paths.len);
    try std.testing.expect(m.figures.items[fi].draft.len > 0);
    try std.testing.expect(m.sketches.items[si].accepted != null);
    try m.acceptSketch(si);
    try std.testing.expectEqual(1, m.figures.items[fi].inks.len);
    try std.testing.expect(m.figures.items[fi].pending == null);
    // A fill, then discarded: the drawing as it was.
    try m.setFillDraft(si, &.{c}, true, true);
    try std.testing.expectEqual(0, m.figures.items[fi].fills.len);
    try m.discardSketchDraft(si);
    try std.testing.expectEqual(0, m.figures.items[fi].fills.len);
    try std.testing.expect(m.figures.items[fi].pending == null);
    try std.testing.expectEqual(1, m.figures.items[fi].inks.len);
}

test "several drawings over one sketch: the editor inks in the current one, a panel carries its own" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Plate");
    const c = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } });
    const dot = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 2 } });
    try m.setInk(si, c, true);
    const first = m.sketchFigure(m.sketches.items[si].id).?;
    // A second drawing: the dot inked there only.
    const second = try m.addDrawing(si, "Engraved");
    try std.testing.expectEqual(second, m.sketchFigure(m.sketches.items[si].id).?);
    try m.setInk(si, dot, true);
    try std.testing.expectEqual(1, m.figures.items[first].inks.len);
    try std.testing.expectEqual(1, m.figures.items[second].inks.len);
    // A panel made now carries the current drawing (the dot's).
    const p = try m.insertSketchPanel(0, si, .{ .x = 0, .y = 0 });
    var ink_w: f64 = 0;
    for (m.panels.items[p].art.items) |x| if (x.sketch_ink) {
        ink_w = x.box().width();
    };
    try std.testing.expectApproxEqAbs(4.3, ink_w, 0.05);
    // Switched to the first: the ring.
    try m.setPanelDrawing(p, m.figures.items[first].id);
    for (m.panels.items[p].art.items) |x| if (x.sketch_ink) {
        ink_w = x.box().width();
    };
    try std.testing.expectApproxEqAbs(20.3, ink_w, 0.05);
    // The editor's drawing changed back: the panel keeps its own.
    try m.setSketchDrawing(si, m.figures.items[second].id);
    try m.setInk(si, dot, false);
    try std.testing.expectApproxEqAbs(20.3, m.panels.items[p].art.items[0].box().width(), 0.05);
}

/// A composite object's error, as a model's.
/// Sealing as an editing rule (the owner, 2026-11-26): an object's members
/// and its own constraints are changed only through its properties and
/// the transforms it leaves free; constraints from its parts to geometry
/// outside it are made and edited as any others. Dragging is a transform
/// and goes through; where a dimension is drawn is not a change to it.
/// A tessellation of the closed paths pieces `found` make in `sk`, one
/// tile centred at `at` (null: their box's centre), `spacing` apart (0: a
/// fifth of the box's smaller side): its geometry.
fn tessellateFound(sk: *sketch_.Sketch, al: std.mem.Allocator, found: []const sketch_.pieces.Found, at: ?geom.Point, sides: u32, spacing_in: f64, whole: bool) Model.Error!u32 {
    var ps: std.ArrayList(sketch_.pieces.Piece) = .empty;
    for (found) |f| if (try sketch_.pieces.attach(sk, al, f, true)) |p| try ps.append(al, p);
    if (ps.items.len == 0) return error.NotEnclosed;
    var segs: std.ArrayList(geom.Segment) = .empty;
    for (ps.items) |p| try sketch_.pieces.appendSegments(sk, al, p, &segs);
    const ch = try sketch_.Sketch.chain(al, segs.items);
    if (ch.wires.len == 0 or ch.open > 0) return error.NotEnclosed;
    var b: geom.Box = .empty;
    for (segs.items) |sg| b = b.join(sg.bounds());
    var spacing = spacing_in;
    if (!(spacing > 0)) spacing = if (b.isEmpty()) 10 else @max(0.5, @min(b.width(), b.height()) / 5);
    const c = at orelse geom.Point{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 };
    const obj = sketch_.composite.addTessellation(sk, al, ps.items, c, sides, spacing, whole) catch |err| return compositeError(err);
    return sketch_.composite.macroGeometry(sk, obj) orelse return error.BadSize;
}

/// Pieces `add` put in `list`, or taken out where it holds them already:
/// a boundary combined even-odd (two faces' shared side goes; a path
/// inside another becomes a hole). `list` grows from the model's arena.
fn xorPieces(a: std.mem.Allocator, list: *std.ArrayList(sketch_.pieces.Piece), add: []const sketch_.pieces.Piece) std.mem.Allocator.Error!void {
    outer: for (add) |p| {
        for (list.items, 0..) |q, i| if (q.eql(p)) {
            _ = list.orderedRemove(i);
            continue :outer;
        };
        try list.append(a, p);
    }
}

fn sealedEdit(sk: *const sketch_.Sketch, edit: SketchEdit) Model.Error!void {
    const c_ = sketch_.composite;
    const refused = switch (edit) {
        .remove => |g| c_.sealedGeometry(sk, g),
        .physical_when => |e| c_.sealedGeometry(sk, e.g),
        .constrain => |c| c_.sealsConstraint(sk, c),
        .unconstrain => |c| c_.sealedConstraint(sk, c),
        .value => |e| c_.sealedConstraint(sk, e.c),
        .expr => |e| c_.sealedConstraint(sk, e.c),
        .reference => |e| c_.sealedConstraint(sk, e.c),
        else => false,
    };
    if (refused) return error.Sealed;
}

/// `v` mm, to the nanometre where it is that close to it: what a solve
/// leaves of a value typed.
fn cleanMm(v: f64) f64 {
    const r = @round(v * 1e9) / 1e9;
    return if (@abs(v - r) < 1e-10) r else v;
}

/// Box `b` as an outline, counter-clockwise.
fn boxOutline(a: std.mem.Allocator, b: geom.Box) std.mem.Allocator.Error!geom.Region {
    const segs = try a.alloc(geom.Segment, 4);
    const c = [4]geom.Point{ .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1, .y = b.y1 }, .{ .x = b.x0, .y = b.y1 } };
    for (0..4) |i| segs[i] = .{ .line = .{ c[i], c[(i + 1) % 4] } };
    const cs = try a.alloc(geom.Wire, 1);
    cs[0] = .{ .segments = segs };
    return .{ .wires = cs };
}

/// Outline `o` (filled even-odd) moved in by `d` mm: what is left when
/// everything within `d` of its edge is taken away. Grown from outside
/// (`geom.grow` on the box round it with `o` as a hole), the holes of
/// the result being `o` shrunk. Straight pieces within `tol`; `d` of zero
/// or less gives `o`.
pub fn shrinkOutline(a: std.mem.Allocator, o: geom.Region, d: f64, tol: f64) std.mem.Allocator.Error!geom.Region {
    if (!(d > 0) or o.wires.len == 0) return o;
    const b = o.bounds();
    const pad = d * 2 + 1;
    const big = try boxOutline(a, .{ .x0 = b.x0 - pad, .y0 = b.y0 - pad, .x1 = b.x1 + pad, .y1 = b.y1 + pad });
    var cs: std.ArrayList(geom.Wire) = .empty;
    try cs.append(a, big.wires[0]);
    // Each of its contours wound against the box's, so it is a hole in it.
    for (o.wires) |c| {
        const segs = try a.alloc(geom.Segment, c.segments.len);
        for (c.segments, 0..) |sg, i| segs[c.segments.len - 1 - i] = sg.reversed();
        var area: f64 = 0;
        for (c.segments) |sg| area += sg.areaTerm();
        try cs.append(a, if (area > 0) .{ .segments = segs } else c);
    }
    const grown = try geom.grow.grow(a, .{ .wires = cs.items }, d, tol);
    // Its holes: every loop but the outermost (the largest).
    var big_i: usize = 0;
    var big_a: f64 = -1;
    for (grown.wires, 0..) |c, i| {
        var area: f64 = 0;
        for (c.segments) |sg| area += sg.areaTerm();
        if (@abs(area) > big_a) {
            big_a = @abs(area);
            big_i = i;
        }
    }
    var kept: std.ArrayList(geom.Wire) = .empty;
    for (grown.wires, 0..) |c, i| if (i != big_i) try kept.append(a, c);
    return .{ .wires = kept.items };
}

fn libraryError(err: sketch_.library.Error) Model.Error {
    return switch (err) {
        error.NoSuchGroup, error.NotAnObject => error.NoSuchItem,
        error.NotSiblings, error.Sealed, error.NameTaken => error.BadValue,
        else => |e| e,
    };
}

fn filletError(err: sketch_.fillet.Error) Model.Error {
    return switch (err) {
        error.NotStraight, error.Parallel, error.NotACorner => error.BadJoin,
        error.TooLarge => error.BadSize,
        error.NoSuchGroup => error.NoSuchItem,
        error.NotSiblings, error.Sealed, error.NameTaken => error.BadValue,
        else => |e| e,
    };
}

fn compositeError(err: sketch_.composite.Error) Model.Error {
    return switch (err) {
        error.NoSuchGroup, error.NotAnObject => error.NoSuchItem,
        error.NotSiblings, error.Sealed, error.TooFewBindPoints, error.NameTaken => error.BadValue,
        else => |e| e,
    };
}

test "a sketch's drawing placed on a panel follows the sketch when accepted, at its scale" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Badge");
    const c = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } });
    try m.setInk(si, c, true);
    const fi = m.sketchFigure(m.sketches.items[si].id).?;
    const p = try m.addPanel("plate", 100, 60);
    const ai = try m.placeFigureOnPanel(p, fi, .{ .x = 30, .y = 20 }, 40.6);
    try std.testing.expectApproxEqAbs(40.6, m.panels.items[p].art.items[ai].box().width(), 1e-6);
    // A bigger ring drawn and inked in a draft: the panel waits.
    const big = try m.editSketchDraft(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 20 } });
    try m.setInkDraft(si, big, true);
    try std.testing.expectApproxEqAbs(40.6, m.panels.items[p].art.items[ai].box().width(), 1e-6);
    // Accepted: twice the size at the same scale (2:1), the centre kept.
    try m.acceptSketch(si);
    const x = m.panels.items[p].art.items[ai];
    try std.testing.expectApproxEqAbs(80.6, x.box().width(), 0.05);
    try std.testing.expectApproxEqAbs(10, x.box().x0, 0.05);
}

test "a linked image is written without its bytes, which come back from the run's store" {
    const native = @import("graven_format_native");
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const bytes = "LINKED-IMAGE-BYTES-0123456789";
    const ii = try m.addImageFile("Forest", bytes, .png, 4, 4, .{ .r = 1, .g = 2, .b = 3 }, "Forest.png");
    const h = linked_.put(bytes);
    try m.linkImageFile(m.image_files.items[ii].id, "images/Forest.png", &h);
    const enc = try native.encode(std.testing.allocator, &m);
    defer std.testing.allocator.free(enc);
    try std.testing.expect(std.mem.indexOf(u8, enc, bytes) == null);
    var r = try native.decode(std.testing.allocator, enc);
    defer r.deinit();
    try std.testing.expectEqualStrings("images/Forest.png", r.image_files.items[ii].path);
    try std.testing.expectEqualStrings(bytes, r.image_files.items[ii].data);
}

test "a figure's placement is written without its ink, made again on reading at its width" {
    const native = @import("graven_format_native");
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Badge");
    const c = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } });
    try m.setInk(si, c, true);
    const fi = m.sketchFigure(m.sketches.items[si].id).?;
    const p = try m.addPanel("plate", 100, 60);
    const ai = try m.placeFigureOnPanel(p, fi, .{ .x = 30, .y = 20 }, 40.6);
    const before = m.panels.items[p].art.items[ai];
    const bytes = try native.encode(std.testing.allocator, &m);
    defer std.testing.allocator.free(bytes);
    var r = try native.decode(std.testing.allocator, bytes);
    defer r.deinit();
    const after = r.panels.items[p].art.items[ai];
    try std.testing.expectEqual(before.id, after.id);
    try std.testing.expectEqual(before.shapes.len, after.shapes.len);
    try std.testing.expectApproxEqAbs(before.box().width(), after.box().width(), 1e-9);
    try std.testing.expectApproxEqAbs(before.box().x0, after.box().x0, 1e-9);
    // The figure's own paths, drawn over the sketch, are made again too.
    try std.testing.expectEqual(m.figures.items[fi].paths.len, r.figures.items[fi].paths.len);
}

test "removing a sketch removes its own space and its drawings, with their placements" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Badge");
    const sid = m.sketches.items[si].id;
    const c = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } });
    try m.setInk(si, c, true);
    const fi = m.sketchFigure(sid).?;
    _ = try m.addDrawing(si, "Second");
    const p = try m.addPanel("plate", 100, 60);
    _ = try m.placeFigureOnPanel(p, fi, .{ .x = 30, .y = 20 }, 20);
    try std.testing.expectEqual(2, m.spaces.items.len);
    try m.removeSketch(si);
    try std.testing.expectEqual(1, m.spaces.items.len);
    try std.testing.expectEqual(null, m.homeOf(sid));
    try std.testing.expectEqual(0, m.figures.items.len);
    try std.testing.expectEqual(0, m.panels.items[p].art.items.len);
}

test "an array grid's spacing and first point, typed, move its object; a grid following it takes its shape; its panel carries it" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const plate = try m.addPanel("Plate", 128, 62);
    const keys = try m.addPanel("Keys", 128, 62);
    try m.movePanel(keys, .{ .x = 143, .y = 0 });
    const gi = try m.addArray(.{ .panel = plate }, .{ .x = 10, .y = 50 }, false, 4, 3, .{ .x = 40, .y = 30 }, 0);
    var sh = m.gridShape(.{ .panel = plate }, gi);
    try std.testing.expectApproxEqAbs(10, sh.pitch_x, 1e-9);
    sh.cols = 10;
    sh.rows = 4;
    sh.pitch_x = 11.43;
    sh.pitch_y = 12.7;
    try m.setGridShape(.{ .panel = plate }, gi, sh, .remove);
    try m.moveGrid(.{ .panel = plate }, gi, .{ .x = 12.565, .y = 50 });
    const got = m.gridShape(.{ .panel = plate }, gi);
    try std.testing.expectEqual(@as(u32, 10), got.cols);
    try std.testing.expectEqual(@as(u32, 4), got.rows);
    try std.testing.expectApproxEqAbs(11.43, got.pitch_x, 1e-9);
    try std.testing.expectApproxEqAbs(12.7, got.pitch_y, 1e-9);
    const p = m.gridPoint(.{ .panel = plate }, gi, 9, 3);
    try std.testing.expectApproxEqAbs(12.565 + 9 * 11.43, p.x, 1e-9);
    try std.testing.expectApproxEqAbs(50 - 3 * 12.7, p.y, 1e-9);
    // The keys' grid follows it.
    const kg = try m.addLinkedGrid(.{ .panel = keys }, m.gridOrigin(.{ .panel = plate }, gi), m.panels.items[plate].grids.items[gi].id);
    const ks = m.gridShape(.{ .panel = keys }, kg);
    try std.testing.expectApproxEqAbs(11.43, ks.pitch_x, 1e-9);
    try std.testing.expectEqual(@as(u32, 10), ks.cols);
    try std.testing.expectApproxEqAbs(12.565, m.gridOrigin(.{ .panel = keys }, kg).x, 1e-9);
    // The plate moved: its array with it.
    try m.movePanel(plate, .{ .x = 5, .y = 7 });
    try std.testing.expectApproxEqAbs(12.565, m.gridOrigin(.{ .panel = plate }, gi).x, 1e-9);
    try std.testing.expectApproxEqAbs(50, m.gridOrigin(.{ .panel = plate }, gi).y, 1e-9);
}

test "an extension's data sheet: values in base units; a read-only reference copy; an editable copy" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const id = try m.addSheetCsv("Unified inch", @import("graven_testdata").unified_inch_csv, "ext:fasteners@0.1.0/sheets/unified-inch.csv");
    try std.testing.expect(m.sheetMatchesCsv(m.sheets.items[0], @import("graven_testdata").unified_inch_csv));
    // Read-only only as a copy of a built-in (pretended here).
    m.sheets.items[0].builtin = "css-named-colours";
    try std.testing.expectEqual(@as(usize, 1), m.sheets.items.len);
    const row = m.sheetRowNamed(id, "1/4-20").?;
    const col = m.sheetColumnNamed(id, "Clearance normal").?;
    try std.testing.expectApproxEqAbs(0.2656 * 25.4, m.sheetValue(id, row, col).?, 1e-9);
    try std.testing.expectEqual(@as(?f64, 20), m.sheetValue(id, row, m.sheetColumnNamed(id, "Threads per inch").?));
    try std.testing.expectEqual(@as(?f64, null), m.sheetValue(id, row, m.sheetColumnNamed(id, "Normal drill").?));
    try std.testing.expectError(error.Sealed, m.setSheetCell(id, row, col + 1, "0.3"));
    m.sheets.items[0].builtin = "";
    const copy = try m.copySheet(id, "My inch screws");
    try m.setSheetCell(copy, row, col + 1, "7mm");
    try std.testing.expectApproxEqAbs(7, m.sheetValue(copy, row, col).?, 1e-9);
    var rows: std.ArrayList(usize) = .empty;
    defer rows.deinit(std.testing.allocator);
    var cols: std.ArrayList(usize) = .empty;
    defer cols.deinit(std.testing.allocator);
    try m.sheetProblems(std.testing.allocator, copy, &rows, &cols);
    try std.testing.expectEqual(@as(usize, 0), rows.items.len + cols.items.len);
    try m.setSheetCell(copy, row, col + 1, "7deg");
    try m.sheetProblems(std.testing.allocator, copy, &rows, &cols);
    try std.testing.expectEqualSlices(usize, &.{col}, cols.items);
    // The file keeps both, the first's source with it; an older copy of
    // a built-in since moved into an extension opens editable.
    m.sheets.items[0].builtin = "unified-inch";
    const native = @import("graven_format_native");
    const bytes = try native.encode(std.testing.allocator, &m);
    defer std.testing.allocator.free(bytes);
    var back = try native.decode(std.testing.allocator, bytes);
    defer back.deinit();
    try std.testing.expect(!back.sheets.items[0].readOnly());
    try std.testing.expectEqualStrings("ext:fasteners@0.1.0/sheets/unified-inch.csv", back.sheets.items[0].sources.items[0].uri);
    try std.testing.expectEqual(ColumnKind.number, back.sheets.items[0].measure(m.sheetColumnNamed(id, "Threads per inch").?).kind);
}

test "named colours: a CSS name taken by a pen and a fill, linked, detached, saved" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const pen = try m.addStrokeStyle("Pen", .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .width = 0.3 });
    const hatch = try m.addFillStyle("Fill", .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .pattern = .solid });
    // A loose name finds the CSS row; the catalogue is copied in once.
    try m.setStrokeColourByName(pen, "Steel Blue");
    try m.setFillColourByName(hatch, "steelblue");
    try std.testing.expectEqual(@as(usize, 1), m.colours.items.len);
    try std.testing.expectEqual(@as(usize, 1), m.sheets.items.len);
    const c = m.colours.items[0];
    try std.testing.expectEqualStrings("steelblue", m.nameOf(c));
    try std.testing.expect(c.linked() and c.value.additive());
    const sb = art_.Color{ .r = 0x46, .g = 0x82, .b = 0xb4 };
    try std.testing.expectEqual(sb, m.stroke_styles.items[0].stroke.color);
    try std.testing.expectEqual(sb, m.fill_styles.items[0].color);
    try std.testing.expectError(error.NoSuchObject, m.colourByName("steel"));
    // A linked value is the row's until detached; then pens follow it.
    try std.testing.expectError(error.Sealed, m.setColourValue(c.id, "#ff0000"));
    try m.detachColour(c.id);
    try m.setColourValue(c.id, "#ff0000");
    try std.testing.expectEqual(art_.Color{ .r = 255, .g = 0, .b = 0 }, m.stroke_styles.items[0].stroke.color);
    // A value typed on the pen lets go of the colour.
    var st = m.stroke_styles.items[0].stroke;
    st.color = .{ .r = 1, .g = 2, .b = 3 };
    try m.setStrokeStyle(pen, "Pen", st);
    try std.testing.expectEqual(ObjectId.none, m.stroke_styles.items[0].colour);
    try std.testing.expectEqual(c.id, m.fill_styles.items[0].colour);
    // Own colours: named once.
    _ = try m.addColour("Gold leaf", "#c8961e");
    try std.testing.expectError(error.BadValue, m.addColour("gold-leaf", "#000000"));
    const native = @import("graven_format_native");
    const bytes = try native.encode(std.testing.allocator, &m);
    defer std.testing.allocator.free(bytes);
    var back = try native.decode(std.testing.allocator, bytes);
    defer back.deinit();
    try std.testing.expectEqual(@as(usize, 2), back.colours.items.len);
    try std.testing.expectEqual(c.id, back.fill_styles.items[0].colour);
    try std.testing.expectEqual(@as(u8, 0xc8), back.colours.items[1].value.srgb.r);
}

test "a palette of the user's as a colour sheet: its names found before the built-ins'" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const pen = try m.addStrokeStyle("Pen", .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .width = 0.3 });
    const sh = try m.addColourSheet("Filaments", "Name,Colour [colour]\n\"Galaxy Black\",#1b1b1f\n\"Gold\",#c8961e\n");
    try std.testing.expect(!m.sheets.items[m.sheetIndex(sh).?].readOnly());
    // "gold" is a CSS name too: the user's catalogue comes first.
    try m.setStrokeColourByName(pen, "gold");
    try std.testing.expectEqual(art_.Color{ .r = 0xc8, .g = 0x96, .b = 0x1e }, m.stroke_styles.items[0].stroke.color);
    try std.testing.expectEqual(sh, m.colours.items[0].sheet);
    try std.testing.expectEqual(@as(usize, 1), m.sheets.items.len);
    try std.testing.expectError(error.BadValue, m.addColourSheet("x", "Name,Size [mm]\nA,3\n"));
}

test "a parameter linked to a sheet's cell: applied, again when the cell changes, renamed rows followed, dropped with its object" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Plate");
    const g = try m.editSketch(si, .{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 5, .object = true } });
    const sk = &m.sketches.items[si].sketch;
    const obj = sk.geometry.items[g].group;
    const r = (try sk.groups.get(obj)).paramNamed("r").?.id;
    const sheet = try m.addSheetCsv("Mine", @import("graven_testdata").iso_metric_coarse_csv, "");
    _ = try m.linkParam(si, obj, r, sheet, "M3", "Clearance normal");
    try std.testing.expectApproxEqAbs(3.4, try sketch_.library.value(&m.sketches.items[si].sketch, obj, r), 1e-6);
    try std.testing.expectEqual(ParamLinkState.holds, m.paramLinkState(m.param_links.items[0]));
    // The cell changes: applied again.
    const row = m.sheetRowNamed(sheet, "M3").?;
    try m.setSheetCell(sheet, row, m.sheetColumnNamed(sheet, "Clearance normal").? + 1, "3.5");
    try std.testing.expectApproxEqAbs(3.5, try sketch_.library.value(&m.sketches.items[si].sketch, obj, r), 1e-6);
    // The row renamed: the link follows.
    try m.setSheetCell(sheet, row, 0, "M3 (mine)");
    try std.testing.expectEqualStrings("M3 (mine)", m.param_links.items[0].row);
    // Resized by hand: free, and the link says it differs.
    _ = try m.editSketch(si, .{ .param_apply = .{ .object = obj, .param = r, .value = 4 } });
    try std.testing.expectEqual(ParamLinkState.differs, m.paramLinkState(m.param_links.items[0]));
    // The sheet gone: no value.
    try m.removeSheet(sheet);
    try std.testing.expectEqual(ParamLinkState.no_value, m.paramLinkState(m.param_links.items[0]));
    // Exploded: the link goes with its parameter.
    _ = try m.editSketch(si, .{ .explode = obj });
    try m.syncSheets();
    try std.testing.expectEqual(@as(usize, 0), m.param_links.items.len);
}

test "line art turns about its centre, or a point chosen, its drawing kept when the pivot moves" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const p = try m.placePanel("A", .{ .w = 50, .h = 50 }, .{ .x = 0, .y = 0 });
    const i = try m.addArt(p, .{ .name = "art", .at = .{ .x = 10, .y = 5 }, .shapes = &.{} });
    try m.setArtTransform(p, i, .{ .rotate = 0.7, .skew_x = 0.2 });
    const q: geom.Point = .{ .x = 3, .y = -2 };
    const before = m.panels.items[p].art.items[i].matrix().apply(q);
    try m.setArtPivot(p, i, .{ .x = 4, .y = 1 });
    const pa = m.panels.items[p].art.items[i];
    const after = pa.matrix().apply(q);
    try std.testing.expectApproxEqAbs(before.x, after.x, 1e-12);
    try std.testing.expectApproxEqAbs(before.y, after.y, 1e-12);
    // The next turn leaves the chosen point where it is drawn.
    const at = pa.matrix().apply(.{ .x = 4, .y = 1 });
    try m.setArtTransform(p, i, .{ .rotate = 1.9, .skew_x = 0.2 });
    const now = m.panels.items[p].art.items[i].matrix().apply(.{ .x = 4, .y = 1 });
    try std.testing.expectApproxEqAbs(at.x, now.x, 1e-12);
    try std.testing.expectApproxEqAbs(at.y, now.y, 1e-12);
}

fn flowNames(m: *const Model, flow_id: ObjectId, buf: []u8) []const u8 {
    var n: usize = 0;
    const f = m.flows.items[m.flowIndex(flow_id).?];
    for (f.items.items) |item| {
        const t = item.tileOf() orelse continue;
        const piece = std.fmt.bufPrint(buf[n..], "{s}{s}", .{ if (n > 0) " " else "", m.tileConst(t).designator }) catch break;
        n += piece.len;
    }
    return buf[0..n];
}


test "a build sheet makes a piece per row and copy, in its order, and follows its rows" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Sheet", 210, 297);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const rows = try m.addTracks(.{ .panel = p }, .{ .name = "Deck", .origin = .{ .x = 10, .y = 280 }, .style = body, .count = 3, .length = 3, .pitch = 88 });
    const deck = m.trackFlow(.{ .panel = p }, rows).?.id;
    const card = try m.addPrototype("Card", .{ .unit = 88, .tracks = &.{ .{ .name = "title" }, .{ .name = "value" } } });
    const id = try m.addBuildSheet("Transmissions", card, deck);
    var buf: [256]u8 = undefined;
    // One row, one piece, at once.
    try std.testing.expectEqualStrings("Card1", flowNames(&m, deck, &buf));
    // Rows and quantities: pieces in the sheet's order, copies together.
    try m.setSheetCell(id, 0, 0, "Solar flare");
    try m.setSheetCell(id, 0, 1, "Solar flare");
    try m.addSheetRow(id, null, "Meteor shower");
    try m.setSheetCell(id, 1, 3, "3");
    try std.testing.expectEqualStrings("SolarFlare MeteorShower MeteorShowerCopy2 MeteorShowerCopy3", flowNames(&m, deck, &buf));
    // The cells drive the pieces' slots, and typing on a piece edits its row.
    const first = m.flows.items[m.flowIndex(deck).?].items.items[0].tileOf().?;
    const t1 = try slotText(&m, first, "title");
    defer std.testing.allocator.free(t1);
    try std.testing.expectEqualStrings("Solar flare", t1);
    const copy3 = m.findTile("MeteorShowerCopy3").?;
    try m.setTileTrackText(copy3, m.tileTrackNamed(copy3, "value").?, "50");
    const si = m.sheetIndex(id).?;
    try std.testing.expectEqualStrings("50", m.sheets.items[si].dataCell(1, 1));
    const t2 = try slotText(&m, m.findTile("MeteorShower").?, "value");
    defer std.testing.allocator.free(t2);
    try std.testing.expectEqualStrings("50", t2);
    // A piece removed: its row makes one fewer; the copies after it move down.
    const copy2 = m.findTile("MeteorShowerCopy2").?;
    m.removeTile(copy2);
    try m.syncSheets();
    try std.testing.expectEqualStrings("2", m.sheets.items[si].dataCell(1, 2));
    try std.testing.expectEqualStrings("SolarFlare MeteorShower MeteorShowerCopy2", flowNames(&m, deck, &buf));
    // The same tile, renamed, not a new one.
    try std.testing.expectEqual(copy3, m.findTile("MeteorShowerCopy2").?);
    // Reordered by the sheet, renamed by the row's name, dropped with its row.
    try m.addSheetRow(id, 0, "Comet");
    try m.setSheetCell(id, 2, 0, "Meteor storm");
    try std.testing.expectEqualStrings("Comet SolarFlare MeteorStorm MeteorStormCopy2", flowNames(&m, deck, &buf));
    try m.removeSheetRow(id, 1);
    try std.testing.expectEqualStrings("Comet MeteorStorm MeteorStormCopy2", flowNames(&m, deck, &buf));
    // A quantity of 0 makes none.
    try m.setSheetCell(id, 1, 3, "0");
    try std.testing.expectEqualStrings("Comet", flowNames(&m, deck, &buf));
    // Stopped: the pieces stay, as ordinary tiles.
    try m.stopBuildSheet(id);
    try m.addSheetRow(id, null, "Eclipse");
    try std.testing.expectEqualStrings("Comet", flowNames(&m, deck, &buf));
    try std.testing.expect(m.tileConst(m.findTile("Comet").?).made == null);
}

test "a reference column: cells name objects of its kind, held by ID, following renames" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Sheet", 210, 297);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const rows = try m.addTracks(.{ .panel = p }, .{ .name = "Deck", .origin = .{ .x = 10, .y = 280 }, .style = body, .count = 3, .length = 3, .pitch = 88 });
    const deck = m.trackFlow(.{ .panel = p }, rows).?.id;
    const card = try m.addPrototype("Card", .{ .unit = 88, .tracks = &.{.{ .name = "title" }} });
    const rocket = try m.addPrototype("Rocket", .{});
    const id = try m.addBuildSheet("Cards", card, deck);
    try m.addSheetColumn(id, null, "template");
    const si = m.sheetIndex(id).?;
    const col = m.sheets.items[si].columnCount() - 1;
    try m.setSheetColumnMeasure(id, col, ColumnMeasure.ofSymbol("prototype").?);
    try std.testing.expectEqualStrings("prototype", m.sheets.items[si].measure(col).symbol());
    // A name: linked.
    try m.setSheetCell(id, 0, col + 1, "Rocket");
    try std.testing.expectEqual(rocket, m.cellRef(si, 0, col).?);
    try std.testing.expect(!m.cellBroken(si, 0, col));
    // The object renamed: the cell follows it, still linked.
    try m.setName(m.proto(rocket).id, "Saucer");
    try m.syncSheets();
    try std.testing.expectEqualStrings("Saucer", m.sheets.items[si].dataCell(0, col));
    try std.testing.expectEqual(rocket, m.cellRef(si, 0, col).?);
    // The cell edited: looked up again; a name nothing has is broken.
    try m.setSheetCell(id, 0, col + 1, "Card");
    try std.testing.expectEqual(card, m.cellRef(si, 0, col).?);
    try m.setSheetCell(id, 0, col + 1, "Comet");
    try std.testing.expect(m.cellBroken(si, 0, col));
    var bad_rows: std.ArrayList(usize) = .empty;
    defer bad_rows.deinit(std.testing.allocator);
    var bad_cols: std.ArrayList(usize) = .empty;
    defer bad_cols.deinit(std.testing.allocator);
    try m.sheetProblems(std.testing.allocator, id, &bad_rows, &bad_cols);
    try std.testing.expect(std.mem.indexOfScalar(usize, bad_cols.items, col) != null);
    // Named later: linked then.
    try m.setName(m.proto(rocket).id, "Comet");
    try m.syncSheets();
    try std.testing.expectEqual(rocket, m.cellRef(si, 0, col).?);
}

test "a build sheet's prototype column: a row makes its piece of the prototype it names, remade in place" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Sheet", 210, 297);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const rows = try m.addTracks(.{ .panel = p }, .{ .name = "Deck", .origin = .{ .x = 10, .y = 280 }, .style = body, .count = 3, .length = 3, .pitch = 88 });
    const deck = m.trackFlow(.{ .panel = p }, rows).?.id;
    const deed = try m.addPrototype("Deed", .{ .unit = 88, .tracks = &.{.{ .name = "title" }} });
    const station = try m.addPrototype("Station", .{ .unit = 88, .tracks = &.{.{ .name = "title" }} });
    const id = try m.addBuildSheet("Deeds", deed, deck);
    try m.addSheetRow(id, null, "Two");
    try m.addSheetColumn(id, null, "design");
    const si = m.sheetIndex(id).?;
    const col = m.sheets.items[si].columnCount() - 1;
    try m.setSheetColumnMeasure(id, col, .{ .kind = .reference, .of = .prototype });
    try m.setSheetCell(id, 1, col + 1, "Station");
    try m.syncSheets();
    const f = m.flows.items[m.flowIndex(deck).?].items.items;
    const first = f[0].tileOf().?;
    const second = f[1].tileOf().?;
    try std.testing.expectEqual(deed, m.tileConst(first).prototype);
    try std.testing.expectEqual(station, m.tileConst(second).prototype);
    // Its column is the sheet's own, not unused.
    var bad_rows: std.ArrayList(usize) = .empty;
    defer bad_rows.deinit(std.testing.allocator);
    var bad_cols: std.ArrayList(usize) = .empty;
    defer bad_cols.deinit(std.testing.allocator);
    try m.sheetProblems(std.testing.allocator, id, &bad_rows, &bad_cols);
    try std.testing.expectEqual(0, bad_cols.items.len);
    // Named back: the same tile, its prototype changed.
    try m.setSheetCell(id, 1, col + 1, "Deed");
    try m.syncSheets();
    try std.testing.expectEqual(second, m.flows.items[m.flowIndex(deck).?].items.items[1].tileOf().?);
    try std.testing.expectEqual(deed, m.tileConst(second).prototype);
}

test "an article: pages made from its layout as many as it takes, its text through their body tracks, folios filled" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const li = try m.addPageLayout("A5", 148, 210);
    const lp: Parent = .{ .space = li };
    const text = try m.addTracks(lp, .{ .name = "Text", .origin = .{ .x = 15, .y = 190 }, .style = body, .count = 30, .length = 23.6, .pitch = 5 });
    try m.setRegionBody(lp, text, true);
    const folio = try m.addTracks(lp, .{ .name = "Folio", .origin = .{ .x = 15, .y = 12 }, .kind = .track, .style = body, .count = 1, .length = 23.6, .pitch = 5 });
    _ = try m.insertText(lp, folio, .{ .index = 0 }, "{page} of {pages}", body);
    const flow = try m.addFlow("Rules");
    const ai = try m.addArticle("Rules", m.spaces.items[li].id, flow);
    const id = m.articles.items[ai].id;
    try m.setArticlePages(id, 3);
    try m.syncArticles();
    const pages = try m.articlePages(std.testing.allocator, id);
    defer std.testing.allocator.free(pages);
    try std.testing.expectEqual(3, pages.len);
    for (pages) |p| try std.testing.expect(p != null);
    // The flow runs through the pages' body tracks in page order.
    const f = m.flows.items[m.flowIndex(flow).?];
    try std.testing.expectEqual(3, f.trackCount());
    for (pages, 0..) |p, k| try std.testing.expectEqual(Parent{ .space = p.? }, m.trackById(f.trackAt(k)).?.parent);
    // Page 2's folio.
    const p2: Parent = .{ .space = pages[1].? };
    const items = m.flowItems(p2, 1);
    try std.testing.expectEqualStrings("2 of 3", items[0].what.run.content);
    // Fewer pages: the last goes, the folios say so.
    const flows_before = m.flows.items.len;
    try m.setArticlePages(id, 2);
    try m.syncArticles();
    const after = try m.articlePages(std.testing.allocator, id);
    defer std.testing.allocator.free(after);
    try std.testing.expectEqual(2, after.len);
    try std.testing.expectEqualStrings("1 of 2", m.flowItems(.{ .space = after[0].? }, 1)[0].what.run.content);
    try std.testing.expectEqual(2, m.flows.items[m.flowIndex(flow).?].trackCount());
    try std.testing.expect(m.flows.items.len < flows_before);
    // The overview: an inset a page.
    try std.testing.expectEqual(2, m.spaces.items[m.overviewOf(id).?].views.items.len);
}

test "a sketch's expressions name sheet cells (sheet.row.column): solved again when a cell changes" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Plate");
    const sheet = try m.addSheetCsv("Mine", @import("graven_testdata").iso_metric_coarse_csv, "");
    try std.testing.expectApproxEqAbs(3.4, m.cellValueNamed("Mine.M3.Clearance_normal").?, 1e-9);
    try std.testing.expect(m.cellValueNamed("Mine.M99.Clearance_normal") == null);
    _ = try m.editSketch(si, .{ .param = .{ .name = "hole", .expr = "Mine.M3.Clearance_normal * 2" } });
    try m.syncSheets();
    try std.testing.expectApproxEqAbs(6.8, try m.sketches.items[si].sketch.paramValue("hole"), 1e-9);
    const row = m.sheetRowNamed(sheet, "M3").?;
    try m.setSheetCell(sheet, row, m.sheetColumnNamed(sheet, "Clearance normal").? + 1, "3.5");
    try std.testing.expectApproxEqAbs(7.0, try m.sketches.items[si].sketch.paramValue("hole"), 1e-9);
    // The same cells as an expression table's outside values.
    var cells: Model.CellOutside = .{ .m = &m, .a = std.testing.allocator };
    defer cells.deinit();
    var t: exprs_.Table = .{};
    defer t.deinit(std.testing.allocator);
    const out = cells.outside();
    const d = try t.add(std.testing.allocator, "d", "Mine.M3.Clearance_normal + 1", out);
    try std.testing.expectApproxEqAbs(4.5, try t.value(std.testing.allocator, d, out, m.revision), 1e-9);
}

test "sheet formulas: cells named as sketches name them, ranges, errors; an edit recomputes what reads it" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Plate");
    const sheet = try m.addSheetCsv("Mine", @import("graven_testdata").iso_metric_coarse_csv, "");
    const sx = m.sheetIndex(sheet).?;
    const col = struct {
        fn f(mm: *Model, s: ObjectId, name: []const u8) usize {
            return mm.sheetColumnNamed(s, name).?;
        }
    }.f;
    const m3 = m.sheetRowNamed(sheet, "M3").?;
    const m2 = m.sheetRowNamed(sheet, "M2").?;
    const normal = col(&m, sheet, "Clearance normal");
    const loose = col(&m, sheet, "Clearance loose");
    const nut = col(&m, sheet, "Nut across flats");
    // Its own sheet's row.column, and another sheet's sheet.row.column.
    try m.setSheetCell(sheet, m3, loose + 1, "=M3.Clearance_normal + 0.4");
    try std.testing.expectApproxEqAbs(3.8, m.sheetValue(sheet, m3, loose).?, 1e-9);
    _ = try m.editSketch(si, .{ .param = .{ .name = "slot", .expr = "Mine.M3.Clearance_loose * 2" } });
    try m.syncSheets();
    try std.testing.expectApproxEqAbs(7.6, try m.sketches.items[si].sketch.paramValue("slot"), 1e-9);
    // A value edited: the formula reading it, and the sketch, follow;
    // only what reads it ran.
    try m.setSheetCell(sheet, m3, normal + 1, "3.5");
    // Its add and the copy into the cell: two instructions.
    try std.testing.expectEqual(@as(u32, 2), m.sheetCalc().?.p.last_ran);
    try std.testing.expectApproxEqAbs(3.9, m.sheetValue(sheet, m3, loose).?, 1e-9);
    try std.testing.expectApproxEqAbs(7.8, try m.sketches.items[si].sketch.paramValue("slot"), 1e-9);
    // A range: the block between two cells.
    try m.setSheetCell(sheet, m2, nut + 1, "=SUM(M1_6.Pitch:M2_5.Pitch)");
    try std.testing.expectApproxEqAbs(1.2, m.sheetValue(sheet, m2, nut).?, 1e-9);
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("1.2", m.sheetFormulaShown(sx, m2 + 1, nut + 1, &buf).?);
    // Errors: shown by their labels, no value.
    try m.setSheetCell(sheet, m2, nut + 1, "=1/0");
    try std.testing.expectEqualStrings("#DIV/0!", m.sheetFormulaShown(sx, m2 + 1, nut + 1, &buf).?);
    try std.testing.expect(m.sheetValue(sheet, m2, nut) == null);
    try m.setSheetCell(sheet, m2, nut + 1, "=nope + 1");
    try std.testing.expectEqualStrings("#NAME?", m.sheetFormulaShown(sx, m2 + 1, nut + 1, &buf).?);
    try m.setSheetCell(sheet, m3, normal + 1, "=M3.Clearance_loose");
    try std.testing.expectEqualStrings("#CYCLE!", m.sheetFormulaShown(sx, m3 + 1, normal + 1, &buf).?);
    // Back to a value: the cycle gone.
    try m.setSheetCell(sheet, m3, normal + 1, "3.4");
    try std.testing.expectApproxEqAbs(3.8, m.sheetValue(sheet, m3, loose).?, 1e-9);
    try std.testing.expect(m.sheets.items[sx].measure(loose).accepts("=M3.Pitch"));
    // A row added: the calc made again, the formulas the same.
    try m.addSheetRow(sheet, null, "M99");
    try std.testing.expectApproxEqAbs(3.8, m.sheetValue(sheet, m3, loose).?, 1e-9);
}

test "merged cells: one cell shown, covered cells emptied (Excel) and read as empty; merges follow rows and columns" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const sheet = try m.addSheetCsv("Mine", @import("graven_testdata").iso_metric_coarse_csv, "");
    const sx = m.sheetIndex(sheet).?;
    const sh = m.sheets.items[sx];
    const m2 = m.sheetRowNamed(sheet, "M2").?;
    const pitch = m.sheetColumnNamed(sheet, "Pitch").?;
    // M2 and M2.5's Pitch and Clearance close as one cell.
    try m.mergeSheetCells(sheet, m2 + 1, pitch + 1, 2, 2, false);
    try std.testing.expectEqual(@as(usize, 1), (try sh.mergeList(m.a())).len);
    try std.testing.expect(!sh.covered(m2 + 1, pitch + 1));
    try std.testing.expect(sh.covered(m2 + 2, pitch + 2));
    try std.testing.expectEqual(@as(?f64, 0.4), m.sheetValue(sheet, m2, pitch));
    try std.testing.expect(m.sheetValue(sheet, m2 + 1, pitch) == null);
    // A formula reading a covered cell reads it as empty; a range skips it.
    try m.setSheetCell(sheet, 0, pitch + 2, "=SUM(M1_6.Pitch:M3.Pitch) + M2_5.Pitch");
    try std.testing.expectApproxEqAbs(0.35 + 0.4 + 0.5, m.sheetValue(sheet, 0, pitch + 1).?, 1e-9);
    // A merge it meets joins it.
    try m.mergeSheetCells(sheet, m2 + 2, pitch + 2, 2, 1, false);
    try std.testing.expectEqual(@as(usize, 1), (try sh.mergeList(m.a())).len);
    try std.testing.expectEqual(CellMerge{ .row = @intCast(m2 + 1), .col = @intCast(pitch + 1), .rows = 3, .cols = 2 }, (try sh.mergeList(m.a()))[0]);
    // A row added inside it grows it; one removed above moves it.
    try m.addSheetRow(sheet, m2 + 1, "Mx");
    try std.testing.expectEqual(@as(u32, 4), (try sh.mergeList(m.a()))[0].rows);
    try m.removeSheetRow(sheet, 0);
    try std.testing.expectEqual(@as(u32, @intCast(m2)), (try sh.mergeList(m.a()))[0].row);
    // Unmerged: the covered cells stay empty (merging deleted them, as
    // Excel's does; undo brings them back).
    try m.unmergeSheetCells(sheet, m2 + 1, pitch + 1, 1, 1);
    try std.testing.expectEqual(@as(usize, 0), (try sh.mergeList(m.a())).len);
    try std.testing.expectEqualStrings("", sh.gridCell(m.sheetRowNamed(sheet, "M2.5").? + 1, pitch + 1));
    // Merge across: a merge per row; row 1 and column A merge as any
    // cells do (the grid's counting: A1 = 0, 0).
    try m.mergeSheetCells(sheet, 0, 0, 3, 2, true);
    try std.testing.expectEqual(@as(usize, 3), (try sh.mergeList(m.a())).len);
    try std.testing.expect(sh.covered(0, 1));
}

test "a new worksheet: general columns, column A and row 1 empty, formulas between any of its cells" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const id = try m.addWorksheet("Costs", 3, 4);
    const sh = m.sheets.items[m.sheetIndex(id).?];
    try std.testing.expectEqualStrings("", sh.title(2));
    try std.testing.expectEqualStrings("", sh.key(3));
    try std.testing.expectEqualStrings("", sh.gridCell(0, 0));
    try m.setSheetCell(id, 0, 1, "2");
    try m.setSheetCell(id, 1, 1, "3");
    // Spreadsheet addresses: A the names, row 1 the titles, so the first
    // value cell is B2.
    try m.setSheetCell(id, 3, 1, "=SUM(B2:B4)");
    try std.testing.expectEqual(@as(?f64, 5), m.sheetValue(id, 3, 0));
    try m.setSheetCell(id, 3, 2, "=B2 * 10 + SUM(B2:B3) + Costs.B3");
    try std.testing.expectEqual(@as(?f64, 2 * 10 + 5 + 3), m.sheetValue(id, 3, 1));
    try m.renameSheetColumn(id, 0, "Qty");
    try std.testing.expectEqual(@as(?f64, 5), m.sheetValue(id, 3, 0));
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    try std.testing.expectEqualStrings("AA", try Model.columnLetters(a.allocator(), 26));
    // Column A and row 1 are cells like any other (the owner,
    // 2026-12-11): typed into, read by formulas, and a block past the
    // grid grows it.
    var b: sheet_block_.Block = .init(std.testing.allocator);
    defer b.deinit();
    try b.setCell(0, 0, "7");
    try b.setCell(1, 0, "=A1 * 2");
    try b.setCell(0, 5, "=A1 + A2 + Z99");
    try b.setCell(9, 7, "far");
    try m.applySheetBlock(id, b.edits.items);
    var buf: [64]u8 = undefined;
    const sx = m.sheetIndex(id).?;
    try std.testing.expectEqualStrings("14", m.sheetFormulaShown(sx, 1, 0, &buf).?);
    try std.testing.expectEqualStrings("21", m.sheetFormulaShown(sx, 0, 5, &buf).?);
    const grown = m.sheets.items[sx];
    try std.testing.expectEqual(@as(usize, 10), grown.gridRows());
    try std.testing.expectEqual(@as(usize, 8), grown.gridCols());
    try std.testing.expectEqualStrings("far", grown.gridCell(9, 7));
    try std.testing.expect(grown.gridFormat(7).kind == .general);
}

test "sheet formulas held by cell ID: rows inserted and removed in any sheet, ranges shrink, saved as programs" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const a = try m.addWorksheet("A", 3, 6);
    const b = try m.addWorksheet("Other", 3, 6);
    // B2..B4 on A: 1, 2, 3.
    try m.setSheetCell(a, 0, 1, "1");
    try m.setSheetCell(a, 1, 1, "2");
    try m.setSheetCell(a, 2, 1, "3");
    try m.setSheetCell(a, 4, 1, "=SUM(B2:B4) + B3");
    try m.setSheetCell(b, 0, 1, "=A.B4 * 10");
    const ax = m.sheetIndex(a).?;
    const bx = m.sheetIndex(b).?;
    try std.testing.expectEqual(@as(?f64, 8), m.sheetValue(a, 4, 0));
    try std.testing.expectEqual(@as(?f64, 30), m.sheetValue(b, 0, 0));
    // A row inserted above them on A: both formulas, on A and on the
    // other sheet, print their cells' new addresses.
    try m.addSheetRow(a, 0, "");
    try std.testing.expectEqualStrings("=SUM(B3:B5) + B4", m.sheets.items[ax].gridCell(6, 1));
    try std.testing.expectEqualStrings("=A.B5 * 10", m.sheets.items[bx].gridCell(1, 1));
    try std.testing.expectEqual(@as(?f64, 8), m.sheetValue(a, 5, 0));
    // The range's last row removed: it shrinks (Excel); the cell the
    // other formula names is gone: #REF!.
    try m.removeSheetRow(a, 3);
    try std.testing.expectEqualStrings("=SUM(B3:B4) + B4", m.sheets.items[ax].gridCell(5, 1));
    try std.testing.expectEqualStrings("=#REF! * 10", m.sheets.items[bx].gridCell(1, 1));
    try std.testing.expectEqual(@as(?f64, 5), m.sheetValue(a, 4, 0));
    // Saved: the program, not the text; read back, the text is printed.
    const native = @import("graven_format_native");
    const bytes = try native.encode(std.testing.allocator, &m);
    defer std.testing.allocator.free(bytes);
    var r = try native.decode(std.testing.allocator, bytes);
    defer r.deinit();
    try r.syncSheets();
    try std.testing.expectEqualStrings("=SUM(B3:B4) + B4", r.sheets.items[ax].gridCell(5, 1));
    try std.testing.expectEqual(@as(?f64, 5), r.sheetValue(a, 4, 0));
}

test "sheet cells moved (cut and paste, drag): references follow, overwritten ones #REF!, ranges moved in part stay; merging empties covered cells" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const a = try m.addWorksheet("A", 4, 8);
    const ax = m.sheetIndex(a).?;
    var b: sheet_block_.Block = .init(std.testing.allocator);
    defer b.deinit();
    // B2 5, C2 =B2*2, D2 =SUM(B2:B4), B3 1, B4 2, E2 =F6 (F6 7).
    try b.setCell(1, 1, "5");
    try b.setCell(1, 2, "=B2*2");
    try b.setCell(1, 3, "=SUM(B2:B4)");
    try b.setCell(2, 1, "1");
    try b.setCell(3, 1, "2");
    try b.setCell(5, 5, "7");
    try b.setCell(1, 4, "=F6");
    try m.applySheetBlock(a, b.edits.items);
    const sh = struct {
        fn cell(mm: *Model, x: usize, r: usize, c: usize) []const u8 {
            return mm.sheets.items[x].gridCell(r, c);
        }
    }.cell;
    // B2 moved to F2: what read it reads it there; the range it began
    // (moved in part) stays B2:B4; the moved cell is the same value.
    b.edits.clearRetainingCapacity();
    try b.move(1, 1, 1, 1, 1, 5);
    try m.applySheetBlock(a, b.edits.items);
    try std.testing.expectEqualStrings("=F2*2", sh(&m, ax, 1, 2));
    try std.testing.expectEqualStrings("=SUM(B2:B4)", sh(&m, ax, 1, 3));
    try std.testing.expectEqualStrings("5", sh(&m, ax, 1, 5));
    try std.testing.expectEqualStrings("", sh(&m, ax, 1, 1));
    // Something moved onto F6, which E2 reads: E2 is #REF! (Excel).
    b.edits.clearRetainingCapacity();
    try b.move(2, 1, 1, 1, 5, 5);
    try m.applySheetBlock(a, b.edits.items);
    try std.testing.expectEqualStrings("=#REF!", sh(&m, ax, 1, 4));
    try std.testing.expectEqualStrings("1", sh(&m, ax, 5, 5));
    // Merging C2:D2 empties D2 (Excel's merge deletes covered content).
    b.edits.clearRetainingCapacity();
    try b.add(.{ .merge = .{ .row = 1, .col = 2, .rows = 1, .cols = 2 } });
    try m.applySheetBlock(a, b.edits.items);
    try std.testing.expectEqualStrings("", sh(&m, ax, 1, 3));
    try std.testing.expectEqualStrings("=F2*2", sh(&m, ax, 1, 2));
}

test "sheet cells cut and pasted on another sheet: references follow them there, ones landed on #REF!" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const a = try m.addWorksheet("A", 4, 8);
    const bs = try m.addWorksheet("B", 4, 8);
    var b: sheet_block_.Block = .init(std.testing.allocator);
    defer b.deinit();
    // A: B2 5, C2 =B2*2, D2 =C2+1. B: G5 9, H1 =G5.
    try b.setCell(1, 1, "5");
    try b.setCell(1, 2, "=B2*2");
    try b.setCell(1, 3, "=C2 + 1");
    try m.applySheetBlock(a, b.edits.items);
    b.edits.clearRetainingCapacity();
    try b.setCell(4, 6, "9");
    try b.setCell(0, 7, "=G5");
    try m.applySheetBlock(bs, b.edits.items);
    const sh = struct {
        fn cell(mm: *Model, id: ObjectId, r: usize, c: usize) []const u8 {
            return mm.sheets.items[mm.sheetIndex(id).?].gridCell(r, c);
        }
    }.cell;
    // A's B2:C2 to B's F5:G5.
    try m.moveSheetCells(a, 1, 1, 1, 2, bs, 4, 5);
    try std.testing.expectEqualStrings("", sh(&m, a, 1, 1));
    try std.testing.expectEqualStrings("", sh(&m, a, 1, 2));
    try std.testing.expectEqualStrings("=B.G5 + 1", sh(&m, a, 1, 3));
    try std.testing.expectEqualStrings("5", sh(&m, bs, 4, 5));
    try std.testing.expectEqualStrings("=F5*2", sh(&m, bs, 4, 6));
    try std.testing.expectEqualStrings("=#REF!", sh(&m, bs, 0, 7));
}

test "a builder's path drawn into a sketch: its width an expression of a parameter that names a sheet cell" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Slot");
    _ = try m.addSheetCsv("Mine", @import("graven_testdata").iso_metric_coarse_csv, "");
    _ = try m.editSketch(si, .{ .param = .{ .name = "w", .expr = "Mine.M3.Clearance_normal * 10" } });
    var b: topo_.Builder = .init(std.testing.allocator, 0);
    defer b.deinit();
    const w: topo_.builder.ExprId = @enumFromInt(0);
    _ = b.moveTo(.at(0, 0)).lineTo(.{ .x = .ref(w), .y = .of(0) });
    const bottom = b.last();
    _ = b.tangentArcTo(.{ .x = .ref(w), .y = .of(8) }).lineTo(.at(0, 8)).tangentArcTo(.at(0, 0));
    _ = b.constrain(.{ .horizontal = bottom }).constrain(.{ .length = .{ .edge = bottom, .value = .ref(w) } });
    const g = try m.editSketch(si, .{ .path = .{ .path = try b.path(), .exprs = &.{"w"} } });
    const sk = &m.sketches.items[si].sketch;
    const p0 = try sk.store().point(.{ .geom = g, .role = .start });
    const p1 = try sk.store().point(.{ .geom = g, .role = .end });
    try std.testing.expectApproxEqAbs(34, @abs(p1.x - p0.x), 1e-6);
}

test "the filament list added and copied to edit" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const csv = @import("graven_testdata").fdm_filaments_csv;
    const mine = try m.addSheetCsv("My filaments", csv, "ext:filaments@0.1.0/sheets/fdm-filaments.csv");
    const sh = m.sheets.items[m.sheetIndex(mine).?];
    try std.testing.expect(sh.dataRows().len > 10);
    try std.testing.expect(!sh.readOnly());
    try m.setSheetCell(mine, 0, 0, "Mine");
    try std.testing.expect(!m.sheetMatchesCsv(m.sheets.items[m.sheetIndex(mine).?], csv));
    try m.reloadSheetCsv(mine, csv, "ext:filaments@0.1.0/sheets/fdm-filaments.csv");
    try std.testing.expect(m.sheetMatchesCsv(m.sheets.items[m.sheetIndex(mine).?], csv));
}

test "a sheet from CSV: titles, units as formats, names, its source; editable" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    const id = try m.addSheetCsv("Screws", "Size,Diameter [mm],Note\nM3,3,coarse\nM4,4,\n", "ext:fasteners@0.1.0/sheets/x.csv");
    const sh = m.sheets.items[m.sheetIndex(id).?];
    try std.testing.expectEqualStrings("Size", sh.gridCell(0, 0));
    try std.testing.expectEqualStrings("Diameter (mm)", sh.title(0));
    try std.testing.expectEqual(ColumnKind.length, sh.measure(0).kind);
    try std.testing.expectEqualStrings("M4", sh.key(1));
    try std.testing.expectEqualStrings("ext:fasteners@0.1.0/sheets/x.csv", sh.sources.items[0].uri);
    try std.testing.expect(!sh.readOnly());
    try m.setSheetCell(id, 0, 1, "3.1");
    try std.testing.expect(m.cellNamed("Screws.M3.Diameter") != null);
}







test "typing on a slot bound to one cell edits that cell" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const ws = try m.addWorksheet("Labels", 3, 4);
    try m.applySheetBlock(ws, &.{
        .{ .cell = .{ .row = 1, .col = 1, .text = "one" } },
        .{ .cell = .{ .row = 2, .col = 1, .text = "two" } },
        .{ .cell = .{ .row = 1, .col = 2, .text = "7" } },
    });
    try m.syncSheets();
    const plate = try m.addPanel("Plate", 60, 30);
    const p = try m.addPrototype("cap", .{ .tracks = &.{ .{ .name = "top" }, .{ .name = "num" } } });
    const g = try m.addGrid(.{ .panel = plate }, .{ .x = 10, .y = 10 }, .{ .cols = 1, .rows = 2, .pitch_x = 12, .pitch_y = 12 });
    const st = try m.addStamp(.{ .panel = plate }, g, .{ .name = "Caps", .prototype = p, .w = 8, .h = 8 });
    const a = try m.addInstance(.{ .panel = plate }, g, st, 0, 0);
    const b = try m.addInstance(.{ .panel = plate }, g, st, 0, 1);
    const top = m.tileTrackNamed(a, "top").?;
    _ = try m.bindSlot(p, top, "=Labels.B2");
    // Tile b reads its own cell, over the prototype's binding.
    _ = try m.bindTileSlot(b, top, "=Labels.B3");
    inline for (.{ .{ a, "one" }, .{ b, "two" } }) |want| {
        const d = try slotText(&m, want[0], "top");
        defer std.testing.allocator.free(d);
        try std.testing.expectEqualStrings(want[1], d);
    }
    // Emptied: blank, not 0.
    try m.setTileTrackText(a, top, "");
    const e = try slotText(&m, a, "top");
    defer std.testing.allocator.free(e);
    try std.testing.expectEqualStrings("", e);
    try m.setTileTrackText(a, top, "uno");
    try m.setTileTrackText(b, top, "dos");
    inline for (.{ .{ a, "uno", 1 }, .{ b, "dos", 2 } }) |want| {
        const d = try slotText(&m, want[0], "top");
        defer std.testing.allocator.free(d);
        try std.testing.expectEqualStrings(want[1], d);
        try std.testing.expectEqualStrings(want[1], m.sheets.items[m.sheetIndex(ws).?].gridCell(want[2], 1));
    }
    // More than one cell: typing refused.
    const num = m.tileTrackNamed(a, "num").?;
    _ = try m.bindSlot(p, num, "=Labels.C2 * 2");
    try std.testing.expectError(error.Sealed, m.setTileTrackText(a, num, "x"));
}

test "a dial's labels and a track's text bound to expressions" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const style = try m.addStyle("Label", .{ .cap_height = 2 });
    const si = try m.addSketchSpace("Gauge");
    const pi = std.math.pi;
    const g = try m.editSketch(si, .{ .dial = .{ .c = .{ .x = 0, .y = 0 }, .radii = .{ 30, 25, 27.5, 20 }, .t = .{ 1.25 * pi, 1.25 * pi - 1.5 * pi }, .large = 10, .small = 1 } });
    const obj = sketch_.composite.objectOf(&m.sketches.items[si].sketch, g).?;
    _ = try m.bindDial(si, obj, "=(n - 1) * 10", style, 4, 12);
    const hs = m.homeOf(m.sketches.items[si].id).?;
    var got: usize = 0;
    for (m.regionsIn(.{ .space = hs })) |r| if (r.dial != .none) {
        const fi = m.flowIndex(r.flow).?;
        const t = try Model.itemsText(std.testing.allocator, m.flows.items[fi].items.items);
        defer std.testing.allocator.free(t);
        var b: [8]u8 = undefined;
        try std.testing.expectEqualStrings(try std.fmt.bufPrint(&b, "{d}", .{r.dial_tick * 10}), t);
        got += 1;
    };
    try std.testing.expectEqual(@as(usize, 11), got);
    try m.unbind(.{ .dial = .{ .sketch = m.sketches.items[si].id, .object = obj } });
    for (m.regionsIn(.{ .space = hs })) |r| try std.testing.expect(r.dial == .none);
    // A track's text.
    const ri = try m.addTracks(.{ .space = hs }, .{ .name = "Title", .origin = .{ .x = 0, .y = 40 }, .kind = .track, .style = style, .count = 1, .length = 10, .pitch = 4 });
    const tid = m.regionsIn(.{ .space = hs })[ri].id;
    _ = try m.bindTrack(tid, "=2 * 21");
    const fi = m.flowIndex(m.regionsIn(.{ .space = hs })[ri].flow).?;
    const t = try Model.itemsText(std.testing.allocator, m.flows.items[fi].items.items);
    defer std.testing.allocator.free(t);
    try std.testing.expectEqualStrings("42", t);
}

test "LogicKind names are the saved ones" {
    // Written by name in every file (`LogicFile`): adding a tag is safe;
    // renaming or removing one breaks files (docs/data-model.md,
    // Compatibility). Change this list only on purpose.
    const saved = [_][]const u8{ "regions", "tables", "grids", "groups", "generated", "projections", "ref_planes", "views", "images", "figure_places", "sketch_views", "guides", "panels", "models" };
    inline for (saved) |n| try std.testing.expect(@hasField(LogicKind, n));
}

test "Extent: edges at a coordinate, infinite, or inset within the parent" {
    const inf = std.math.inf(f64);
    const e: Extent = .{ .x0 = .{ .inset = .ofMm(5) }, .y0 = .{ .at = .ofMm(-inf) }, .x1 = .{ .inset = .ofMm(5) }, .y1 = .{ .at = .{ .mm = 20, .value = 20.0 / 25.4, .unit = .in } } };
    const b = e.resolve(.{ .x0 = 0, .y0 = 0, .x1 = 100, .y1 = 50 });
    try std.testing.expectEqual(5, b.x0);
    try std.testing.expectEqual(95, b.x1);
    try std.testing.expectEqual(-inf, b.y0);
    try std.testing.expectEqual(20, b.y1);
    // A parent without end: an inset edge has none either.
    try std.testing.expectEqual(inf, e.resolve(null).x1);
    // Moved: coordinates shift, insets stay.
    const mv = e.moved(.{ .x = .ofMm(3), .y = .ofMm(25.4) });
    try std.testing.expectEqual(5, mv.x0.inset.mm);
    // Kept in the unit it was given in.
    try std.testing.expectEqual(.in, mv.y1.at.unit);
    try std.testing.expectApproxEqAbs(20.0 / 25.4 + 1.0, mv.y1.at.value, 1e-12);
    try std.testing.expectApproxEqAbs(45.4, mv.y1.at.mm, 1e-12);
}

test "fallback extents: a reference plane seen from above, a group by its members" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.placePanel("A", .{ .w = 30, .h = 40 }, .{ .x = 10, .y = 20 });
    const q = try m.placePanel("B", .{ .w = 10, .h = 10 }, .{ .x = 50, .y = 0 });
    const g = try m.makeGroup(&.{ m.panels.items[p].id, m.panels.items[q].id }, "G");
    _ = try m.addRefPlane(0, .{ .origin = .{ 100, 100, 0 }, .size = 20 });
    _ = try m.giveIds();
    try m.syncLogic();
    try m.makeFallbacks();
    const sp = m.spaces.items[0];
    const gb = m.logic.fallback.get(sp.groups.items[0].id).?.extent.resolve(null);
    _ = g;
    try std.testing.expectEqual(geom.Box{ .x0 = 10, .y0 = 0, .x1 = 60, .y1 = 60 }, gb);
    const rb = m.logic.fallback.get(sp.ref_planes.items[0].id).?.extent.resolve(null);
    try std.testing.expectEqual(geom.Box{ .x0 = 90, .y0 = 90, .x1 = 110, .y1 = 110 }, rb);
}

test "sheets on the reactive model: a step per sheet, sheets its formulas name as its sources, only what changed runs" {
    var m: Model = .init(std.testing.allocator);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const in = try m.addWorksheet("In", 3, 3);
    const out = try m.addWorksheet("Out", 3, 3);
    const other = try m.addWorksheet("Other", 3, 3);
    try m.setSheetCell(in, 0, 1, "4");
    try m.setSheetCell(out, 0, 1, "=In.B2 * 2");
    try std.testing.expectEqual(@as(?f64, 8), m.sheetValue(out, 0, 0));
    const rt = m.sheet_react.?;
    const S = space_list_.Sheet;
    const part = struct {
        fn f(mm: *Model, id: ObjectId) *S {
            const obj = space_list_.objectOf(.sheet, mm.sheets.items[mm.sheetIndex(id).?]);
            return space_list_.S.partAs(space_list_.registry(), S, obj).?;
        }
    }.f;
    // Out's formula names In: In is its source.
    try std.testing.expectEqual(@as(usize, 1), part(&m, out).sources.len);
    try std.testing.expect(part(&m, out).sources[0].obj.? == space_list_.objectOf(.sheet, m.sheets.items[m.sheetIndex(in).?]));
    try std.testing.expectEqual(@as(usize, 0), part(&m, in).sources.len);
    // In edited: its step and Out's (through its source) run.
    try m.setSheetCell(in, 0, 1, "5");
    try std.testing.expectEqual(@as(?f64, 10), m.sheetValue(out, 0, 0));
    try std.testing.expectEqual(@as(usize, 2), rt.ran);
    // Other edited: only its step.
    try m.setSheetCell(other, 0, 1, "1");
    try std.testing.expectEqual(@as(usize, 1), rt.ran);
    try std.testing.expectEqual(@as(?f64, 10), m.sheetValue(out, 0, 0));
}
