//! Manufacturing plans (decided 2026-11-19): how a product is made, kept
//! apart from what it is. The design says what each shape is (a panel's
//! outline, its holes, its parts, its legends by slot) and how the stackup
//! extrudes them (`model.Fab`'s layers); a plan says what each part is made
//! of and the operations that make it: a panel waterjet cut, its legends
//! laser engraved, or the whole printed in four filaments.
//!
//! A plan spans one or more panels (its parts), each with a material.
//! Operations run in the order given (free, decided by the owner): each a
//! process profile, applied to stackup layers of any of the plan's parts,
//! with a colour for what it makes where the process can give one. An
//! order a process makes doubtful, a material it cannot work, a colour it
//! cannot give there: flagged, never refused (`warnings`).
//!
//! Colour for solid geometry belongs here, not in the design: what a laser
//! can show on black anodised aluminium (bare metal) is not what it shows
//! on birch (char), and FDM gives the filaments loaded. `results` says
//! what a process can give on a material, the data a manufacturing advisor
//! will later recommend from.
//!
//! Materials, like profiles, are copied into the document from the
//! library here when first used, so a file is whole on its own.

const std = @import("std");
const measure = @import("measure.zig");
pub const PrintFinish = @import("print_finish.zig").PrintFinish;
const model = @import("model.zig");
const process = @import("process.zig");
const art = @import("art.zig");
const geom = @import("graven_geom");

const Allocator = std.mem.Allocator;
const ObjectId = model.ObjectId;
const Color = art.Color;

pub const MaterialKind = enum {
    polymer,
    metal,
    wood,
    paper,
    glass,
    stone,

    pub fn label(k: MaterialKind) []const u8 {
        return switch (k) {
            .polymer => "Polymer",
            .metal => "Metal",
            .wood => "Wood",
            .paper => "Paper and card",
            .glass => "Glass",
            .stone => "Stone",
        };
    }
};

/// How the stock comes.
pub const Form = enum {
    /// Wound filament, for FDM.
    filament,
    /// Flat sheet or plate, in `thicknesses`.
    sheet,
    /// A block, machined.
    block,

    pub fn label(f: Form) []const u8 {
        return switch (f) {
            .filament => "Filament",
            .sheet => "Sheet",
            .block => "Block",
        };
    }
};

/// The surface it comes with, which decides what marking shows.
pub const Surface = enum {
    /// The material throughout.
    bare,
    /// Anodised (aluminium): a dyed layer over bare metal.
    anodised,
    /// Painted or powder coated.
    coated,
    /// A two-colour laminate: a thin cap over a core of another colour.
    laminate,
    /// A circuit board: copper-clad laminate under a solder mask (its
    /// finish), the board's own colour (its core) where the mask is open
    /// and no copper lies.
    solder_mask,

    pub fn label(s: Surface) []const u8 {
        return switch (s) {
            .bare => "Bare",
            .anodised => "Anodised",
            .coated => "Coated",
            .laminate => "Two-colour laminate",
            .solder_mask => "Solder mask (circuit board)",
        };
    }
};

/// A named colour: a finish a material comes in, or what a process makes.
pub const Finish = model.FabColour;

pub const Material = struct {
    name: []const u8,
    kind: MaterialKind,
    form: Form,
    surface: Surface = .bare,
    /// The colours (finishes) it comes in.
    finishes: []const Finish = &.{},
    /// Under the surface: an anodised part's metal, a laminate's core.
    core: ?Finish = null,
    /// The thicknesses it is stocked in, mm (sheet).
    thicknesses: []const f64 = &.{},

    pub fn valid(m: Material) bool {
        if (m.name.len == 0) return false;
        for (m.thicknesses) |t| if (!(t > 0)) return false;
        return true;
    }
};

/// A material the document keeps.
pub const DocMaterial = struct {
    id: ObjectId = .none,
    material: Material,
};

fn rgb(r: u8, g: u8, b: u8) Color {
    return .{ .r = r, .g = g, .b = b };
}

const black: Finish = .{ .name = "black", .color = rgb(0x1e, 0x1e, 0x1e) };
const white: Finish = .{ .name = "white", .color = rgb(0xf4, 0xf4, 0xf0) };
const clear: Finish = .{ .name = "clear", .color = rgb(0xe8, 0xf0, 0xf2) };
const silver: Finish = .{ .name = "bare aluminium", .color = rgb(0xc8, 0xcc, 0xd0) };
const fr4: Finish = .{ .name = "bare FR-4", .color = rgb(0xc9, 0xc0, 0x8a) };

/// Mask colours: the common low-volume houses' six (green, blue, red,
/// black, white, yellow), approximated (the owner, 2026-12-09: no house
/// publishes measured values).
/// What a board house makes on a board, by name: the finishes a PCB
/// operation gives its layers (`results`), and what each is in the
/// house's files (`gerber.zig`).
pub const pcb_silkscreen = "silkscreen";
pub const pcb_exposed_copper = "exposed copper (ENIG)";
pub const pcb_bare_board = fr4.name;
pub const pcb_copper_under_mask = "copper under mask";
/// A cutout style's: its holes plated, a copper ring round them.
pub const pcb_plated = "plated (copper ring)";

/// The materials Graven starts from.
pub const library = [_]Material{
    .{ .name = "PLA", .kind = .polymer, .form = .filament, .finishes = &.{ black, white, .{ .name = "grey", .color = rgb(0x80, 0x80, 0x80) }, .{ .name = "red", .color = rgb(0xc8, 0x20, 0x20) }, .{ .name = "blue", .color = rgb(0x3a, 0x7b, 0xd5) }, .{ .name = "yellow", .color = rgb(0xf0, 0xc8, 0x20) }, .{ .name = "gold", .color = rgb(0xc9, 0xa2, 0x27) } } },
    .{ .name = "PETG", .kind = .polymer, .form = .filament, .finishes = &.{ black, white, clear } },
    .{ .name = "Cast acrylic", .kind = .polymer, .form = .sheet, .finishes = &.{ clear, black, white, .{ .name = "red", .color = rgb(0xc8, 0x20, 0x20) } }, .thicknesses = &.{ 2, 3, 5 } },
    .{ .name = "Engraving laminate, black over white", .kind = .polymer, .form = .sheet, .surface = .laminate, .finishes = &.{black}, .core = white, .thicknesses = &.{1.6} },
    .{ .name = "Aluminium 5052, black anodised", .kind = .metal, .form = .sheet, .surface = .anodised, .finishes = &.{black}, .core = silver, .thicknesses = &.{ 1.5, 2, 3 } },
    .{ .name = "Stainless steel 304", .kind = .metal, .form = .sheet, .finishes = &.{.{ .name = "brushed steel", .color = rgb(0xb4, 0xb8, 0xbc) }}, .thicknesses = &.{ 1, 1.5, 2 } },
    .{ .name = "Greyboard, game board", .kind = .paper, .form = .sheet, .finishes = &.{.{ .name = "grey", .color = rgb(0x9a, 0x96, 0x8e) }}, .thicknesses = &.{ 1.5, 2, 2.5 } },
    .{ .name = "FR-4 PCB, black solder mask", .kind = .polymer, .form = .sheet, .surface = .solder_mask, .finishes = &.{.{ .name = "black solder mask", .color = rgb(0x1a, 0x1c, 0x1e), .look = .{ .gloss = 0.55 } }}, .core = fr4, .thicknesses = &.{ 1.0, 1.6, 2.0 } },
    .{ .name = "FR-4 PCB, green solder mask", .kind = .polymer, .form = .sheet, .surface = .solder_mask, .finishes = &.{.{ .name = "green solder mask", .color = rgb(0x1f, 0x5e, 0x2e), .look = .{ .gloss = 0.55 } }}, .core = fr4, .thicknesses = &.{ 1.0, 1.6, 2.0 } },
    .{ .name = "FR-4 PCB, white solder mask", .kind = .polymer, .form = .sheet, .surface = .solder_mask, .finishes = &.{.{ .name = "white solder mask", .color = rgb(0xf2, 0xf2, 0xee), .look = .{ .gloss = 0.55 } }}, .core = fr4, .thicknesses = &.{ 1.0, 1.6, 2.0 } },
    .{ .name = "FR-4 PCB, blue solder mask", .kind = .polymer, .form = .sheet, .surface = .solder_mask, .finishes = &.{.{ .name = "blue solder mask", .color = rgb(0x1d, 0x4f, 0x91), .look = .{ .gloss = 0.55 } }}, .core = fr4, .thicknesses = &.{ 1.0, 1.6, 2.0 } },
    .{ .name = "FR-4 PCB, red solder mask", .kind = .polymer, .form = .sheet, .surface = .solder_mask, .finishes = &.{.{ .name = "red solder mask", .color = rgb(0xa3, 0x20, 0x2a), .look = .{ .gloss = 0.55 } }}, .core = fr4, .thicknesses = &.{ 1.0, 1.6, 2.0 } },
    .{ .name = "FR-4 PCB, yellow solder mask", .kind = .polymer, .form = .sheet, .surface = .solder_mask, .finishes = &.{.{ .name = "yellow solder mask", .color = rgb(0xd9, 0xb4, 0x00), .look = .{ .gloss = 0.55 } }}, .core = fr4, .thicknesses = &.{ 1.0, 1.6, 2.0 } },
    .{ .name = "Birch plywood", .kind = .wood, .form = .sheet, .finishes = &.{.{ .name = "birch", .color = rgb(0xe2, 0xc9, 0x9a) }}, .thicknesses = &.{ 3, 6 } },
};

/// The library's material named `name`, or null.
pub fn libraryMaterial(name: []const u8) ?Material {
    for (library) |m| if (std.mem.eql(u8, m.name, name)) return m;
    return null;
}

/// How well a process suits a material.
pub const Fit = enum {
    /// It works it as intended.
    good,
    /// It can, with care or a poorer result.
    poor,
    /// It cannot (or must not: a CO2 laser on metal).
    no,
};

/// Whether process `kind` can work material `m`, and why not.
pub fn fit(kind: process.Kind, m: Material) struct { fit: Fit, why: []const u8 = "" } {
    return switch (kind) {
        .fdm => if (m.form == .filament) .{ .fit = .good } else .{ .fit = .no, .why = "FDM prints filament, not sheet or block" },
        .laser_cut => switch (m.kind) {
            .polymer, .wood, .paper => if (m.form == .sheet) .{ .fit = .good } else .{ .fit = .no, .why = "a laser cuts sheet" },
            .metal => .{ .fit = .no, .why = "a CO2 laser does not cut metal (a fibre laser or a waterjet does)" },
            .glass, .stone => .{ .fit = .no, .why = "a laser cracks glass and stone rather than cutting them" },
        },
        .laser_engrave => switch (m.kind) {
            .polymer, .wood, .paper, .stone => .{ .fit = .good },
            .metal => if (m.surface == .anodised or m.surface == .coated) .{ .fit = .good } else .{ .fit = .poor, .why = "bare metal marks dark only with a fibre laser" },
            .glass => .{ .fit = .poor, .why = "glass frosts, with a risk of chipping" },
        },
        .waterjet => switch (m.form) {
            .sheet, .block => if (m.kind == .paper) .{ .fit = .poor, .why = "water soaks paper and card" } else .{ .fit = .good },
            .filament => .{ .fit = .no, .why = "a waterjet cuts sheet and plate" },
        },
        .blade_cut => switch (m.kind) {
            .paper, .polymer => if (m.form == .sheet) .{ .fit = .good } else .{ .fit = .no, .why = "a blade cutter cuts sheet" },
            .wood => if (m.form == .sheet) .{ .fit = .poor, .why = "a blade cuts only thin wood (balsa, veneer)" } else .{ .fit = .no, .why = "a blade cutter cuts sheet" },
            .metal, .glass, .stone => .{ .fit = .no, .why = "a blade cannot cut metal, glass or stone" },
        },
        .pcb => if (m.surface == .solder_mask) .{ .fit = .good } else .{ .fit = .no, .why = "a board house makes boards from copper-clad laminate under a solder mask" },
        .print => switch (m.form) {
            .sheet, .block => if (m.kind == .glass or m.kind == .metal) .{ .fit = .poor, .why = "ink keys poorly to a bare, smooth surface without a primer" } else .{ .fit = .good },
            .filament => .{ .fit = .no, .why = "a printer prints on a face, not filament" },
        },
    };
}

/// The colours process `kind` can give on material `m`: what an operation
/// may assign. Cutting gives none of its own (the material shows).
pub fn results(a: Allocator, kind: process.Kind, m: Material) Allocator.Error![]const Finish {
    var out: std.ArrayList(Finish) = .empty;
    switch (kind) {
        .fdm => try out.appendSlice(a, m.finishes),
        .laser_cut, .waterjet, .blade_cut => {},
        // A board: silkscreen (white, black on a light mask), copper
        // shown through a mask opening (gold), the board itself shown,
        // or copper under the mask (a shade lighter than the mask).
        .pcb => {
            const mask = if (m.finishes.len > 0) m.finishes[0].color else rgb(0x1f, 0x5e, 0x2e);
            // Black silkscreen on a light mask (white, yellow), else white.
            const light = 0.299 * @as(f64, @floatFromInt(mask.r)) + 0.587 * @as(f64, @floatFromInt(mask.g)) + 0.114 * @as(f64, @floatFromInt(mask.b)) > 150;
            try out.append(a, .{ .name = pcb_silkscreen, .color = if (light) rgb(0x1e, 0x1e, 0x1e) else rgb(0xf4, 0xf4, 0xf0) });
            try out.append(a, .{ .name = pcb_exposed_copper, .color = rgb(0xd4, 0xaf, 0x37), .look = .{ .gloss = 0.8, .metallic = 1 } });
            try out.append(a, m.core orelse fr4);
            try out.append(a, .{ .name = pcb_copper_under_mask, .color = .{ .r = @min(255, @as(u16, mask.r) + 0x18), .g = @min(255, @as(u16, mask.g) + 0x18), .b = @min(255, @as(u16, mask.b) + 0x10) }, .look = .{ .gloss = 0.6 } });
        },
        // Full colour: what its image fills say, not a finish to choose.
        .print => {},
        .laser_engrave => switch (m.surface) {
            // The coat taken off: what is under it.
            .anodised, .coated, .laminate, .solder_mask => if (m.core) |c| try out.append(a, c),
            .bare => switch (m.kind) {
                .wood, .paper => try out.appendSlice(a, &.{ .{ .name = "light char", .color = rgb(0xa8, 0x7a, 0x4a) }, .{ .name = "dark char", .color = rgb(0x4a, 0x30, 0x1c) } }),
                .polymer, .glass, .stone => try out.append(a, .{ .name = "frosted", .color = rgb(0xe6, 0xe8, 0xea) }),
                .metal => try out.append(a, .{ .name = "dark mark", .color = rgb(0x38, 0x38, 0x3c) }),
            },
        },
    }
    return out.items;
}

/// A part of a plan: a panel, and what it is made of.
pub const Part = struct {
    panel: @import("space_list.zig").RefOf(model.Face) = .{},
    material: @import("space_list.zig").RefOf(DocMaterial) = .{},
    /// A folding board (plan 8): made as its leaves (the panel's areas
    /// between its folds, cut from board stock) and a printed wrap, the
    /// whole panel and `wrap` mm round it to fold over the edges.
    leaves: bool = false,
    wrap: measure.Length = measure.mm(18),
    /// Which side of it lies on the bed of what prints it (Mnemopyx,
    /// 2026-12-28): up in the plan's 3D view, its 3MF and its checks is
    /// away from the bed. `fab.standing` turns it.
    bed: BedSide = .bottom,
    /// How what prints it is to leave its surfaces (Mnemopyx, 2026-12-28).
    finish: PrintFinish = .{},
};

pub const BedSide = enum {
    bottom,
    top,

    pub fn label(s: BedSide) []const u8 {
        return switch (s) {
            .bottom => "Its bottom",
            .top => "Its top",
        };
    }

    pub fn other(s: BedSide) BedSide {
        return if (s == .bottom) .top else .bottom;
    }
};

/// What an operation works on: a panel's stackup layer (by name), and the
/// colour it gives there, where it gives one.
pub const Target = struct {
    panel: @import("space_list.zig").RefOf(model.Face) = .{},
    layer: []const u8,
    colour: ?Finish = null,
};

pub const Operation = struct {
    name: []const u8,
    /// A process profile of the document's.
    process: @import("space_list.zig").RefOf(model.Process) = .{},
    targets: []const Target = &.{},
    /// Repeats over the same path (engraving deeper, cutting thicker).
    passes: u32 = 1,
    /// A cut's tabs: bridges left uncut, holding each piece in the sheet
    /// until broken out by hand.
    tabs: Tabs = .{},
    /// A print's imposition (plan 5): the pieces build sheets make, laid
    /// out on sheets of media; null: it prints its targets as they are.
    impose: ?Imposition = null,
    /// An FDM print's bed layout (plan 9): the 3D pieces build sheets
    /// make, their copies laid out on the printer's bed; null: it prints
    /// its targets as they are.
    bed: ?BedLayout = null,
    /// The generated objects an FDM operation prints beside its targets,
    /// each where it stands on its canvas.
    objects: []const PrintedObject = &.{},

    /// Object `id` among those it prints.
    pub fn object(op: Operation, id: model.ObjectId) ?PrintedObject {
        for (op.objects) |o| if (model.refId(o.object) == id) return o;
        return null;
    }
};

/// A generated object (an extension's: a Gridfinity bin) an FDM operation
/// prints, and which side of it is on the bed (Mnemopyx, 2026-12-28).
pub const PrintedObject = struct {
    object: @import("space_list.zig").RefOf(model.Generated) = .{},
    bed: BedSide = .bottom,
    finish: PrintFinish = .{},
};

/// An FDM operation's bed layout (plan 9, the owner 2026-12-06): the
/// pieces of `sheets` (build sheets, each row's copies) whose prototype
/// carries a 3D reference or a height, laid out on the printer's bed
/// (its size and filament slots from the process profile), one 3MF a
/// plate.
pub const BedLayout = struct {
    sheets: []const @import("space_list.zig").RefOf(model.LegendSheet) = &.{},
    /// Kept clear round the bed's edge, and between copies, mm.
    margin: measure.Length = measure.mm(5),
    spacing: measure.Length = measure.mm(5),
};

/// How a booklet's sheets are bound (plan 10, the owner 2026-12-06:
/// saddle-stitch and cut-and-stack first).
pub const Binding = enum {
    /// Sheets nested, folded down the middle and stapled on the fold.
    saddle_stitch,
    /// Pages two up in reading order: the sheets cut down the middle,
    /// the left stack laid on the right one, then bound (stapled at the
    /// edge, ring or comb).
    cut_and_stack,

    pub fn label(b: Binding) []const u8 {
        return switch (b) {
            .saddle_stitch => "Saddle-stitch (fold and staple)",
            .cut_and_stack => "Cut and stack",
        };
    }
};

/// How a tiled panel's tiles meet (plan 8, the owner 2026-12-06: both,
/// a setting): overlapping, each glued under the next; or butted, each
/// trimmed at its edge and laid edge to edge on a backing.
pub const Join = enum {
    overlap,
    butt,

    pub fn label(j: Join) []const u8 {
        return switch (j) {
            .overlap => "Overlap and glue",
            .butt => "Butt join, crop marks",
        };
    }
};

/// A sheet a printer takes: its size (portrait, mm), and how far in from
/// each edge it can print.
pub const Media = struct {
    name: []const u8 = "Letter",
    w: measure.Length = measure.mm(215.9),
    h: measure.Length = measure.mm(279.4),
    margin: measure.Length = measure.mm(5),
};

/// Media sizes offered (ISO, North American, the press's SRA3).
pub const media_sizes = [_]Media{
    .{ .name = "Letter", .w = measure.mm(215.9), .h = measure.mm(279.4) },
    .{ .name = "Legal", .w = measure.mm(215.9), .h = measure.mm(355.6) },
    .{ .name = "Tabloid", .w = measure.mm(279.4), .h = measure.mm(431.8) },
    .{ .name = "A5", .w = measure.mm(148), .h = measure.mm(210) },
    .{ .name = "A4", .w = measure.mm(210), .h = measure.mm(297) },
    .{ .name = "A3", .w = measure.mm(297), .h = measure.mm(420) },
    .{ .name = "SRA3", .w = measure.mm(320), .h = measure.mm(450) },
};

/// The sheet a plan prints on or cuts one of its materials from (Mnemopyx,
/// 2026-12-28: "printing on substrate having a sheet size"): each material
/// of a plan has at most one. What is made of filament has none: the
/// machine's build volume is its limit.
pub const Stock = struct {
    material: @import("space_list.zig").RefOf(DocMaterial) = .{},
    w: measure.Length = measure.mm(300),
    h: measure.Length = measure.mm(300),

    pub fn size(s: Stock) [2]f64 {
        return .{ measure.mmOf(s.w), measure.mmOf(s.h) };
    }

    /// Which of `stock_sizes` it is, either way round; null: its own.
    pub fn named(s: Stock) ?usize {
        const x = s.size();
        for (stock_sizes, 0..) |o, i| {
            const y: [2]f64 = .{ measure.mmOf(o.w), measure.mmOf(o.h) };
            for ([2][2]f64{ .{ y[0], y[1] }, .{ y[1], y[0] } }) |t| if (@abs(x[0] - t[0]) < 0.01 and @abs(x[1] - t[1]) < 0.01) return i;
        }
        return null;
    }
};

pub const StockSize = struct { name: []const u8, w: measure.Length, h: measure.Length };

/// Sheet sizes offered: paper, craft cutters', and what plywood, acrylic
/// and metal are commonly cut to.
pub const stock_sizes = [_]StockSize{
    .{ .name = "Letter", .w = measure.mm(215.9), .h = measure.mm(279.4) },
    .{ .name = "Tabloid", .w = measure.mm(279.4), .h = measure.mm(431.8) },
    .{ .name = "A4", .w = measure.mm(210), .h = measure.mm(297) },
    .{ .name = "A3", .w = measure.mm(297), .h = measure.mm(420) },
    .{ .name = "12 × 12 in", .w = measure.mm(304.8), .h = measure.mm(304.8) },
    .{ .name = "12 × 24 in", .w = measure.mm(609.6), .h = measure.mm(304.8) },
    .{ .name = "24 × 48 in", .w = measure.mm(1219.2), .h = measure.mm(609.6) },
    .{ .name = "4 × 8 ft", .w = measure.mm(2438.4), .h = measure.mm(1219.2) },
    .{ .name = "300 × 200 mm", .w = measure.mm(300), .h = measure.mm(200) },
    .{ .name = "600 × 300 mm", .w = measure.mm(600), .h = measure.mm(300) },
    .{ .name = "600 × 400 mm", .w = measure.mm(600), .h = measure.mm(400) },
};

/// How something `size` big (mm: across, deep, and high where that counts)
/// goes in `room`.
pub const Fits = enum { yes, turned, too_big, too_tall };

pub fn fits(size: [3]f64, room: [3]f64) Fits {
    const e = 1e-6;
    const flat = size[0] <= room[0] + e and size[1] <= room[1] + e;
    if (!flat and !(size[1] <= room[0] + e and size[0] <= room[1] + e)) return .too_big;
    if (size[2] > room[2] + e) return .too_tall;
    return if (flat) .yes else .turned;
}

/// How the pieces are cut from a printed sheet (plan 5, the owner
/// 2026-12-05: all three).
pub const CutMethod = enum {
    /// A guillotine or trimmer: pieces share their cuts (no gutter, bleed
    /// only round the outside), cut lines marked in the margins.
    guillotine,
    /// Scissors or a craft knife: a gutter between pieces, crop marks at
    /// their corners.
    scissors,
    /// A die, laser or blade cutter: the pieces' outlines cut, the sheet
    /// registered by marks.
    cutter,

    pub fn label(c: CutMethod) []const u8 {
        return switch (c) {
            .guillotine => "Guillotine or trimmer",
            .scissors => "Scissors or craft knife",
            .cutter => "Die, laser or blade cutter",
        };
    }
};

/// How a duplex sheet turns over: its backs mirrored across its long or
/// its short edge.
pub const BackFlip = enum {
    none,
    long_edge,
    short_edge,

    pub fn label(b: BackFlip) []const u8 {
        return switch (b) {
            .none => "None",
            .long_edge => "Flip on long edge",
            .short_edge => "Flip on short edge",
        };
    }
};

/// A print operation's imposition (plan 5): the pieces of `sheets` (build
/// sheets, in their rows' order, each row's copies) on media.
pub const Imposition = struct {
    sheets: []const @import("space_list.zig").RefOf(model.LegendSheet) = &.{},
    media: Media = .{},
    landscape: bool = false,
    method: CutMethod = .scissors,
    /// Print past each piece's edge, mm.
    bleed: measure.Length = measure.mm(1.5),
    /// Between pieces, mm; below 0: the method's (`gutterFor`).
    gutter: f64 = -1,
    /// Pieces may turn a quarter to fit more to a sheet.
    turn: bool = true,
    backs: BackFlip = .long_edge,
    /// Where the printer puts a back against where it should, mm: the
    /// backs are moved back by it.
    back_offset: geom.Point = .{ .x = 0, .y = 0 },
    /// Panels printed whole (plan 8: a board), tiled over as many sheets
    /// as they take where bigger than the media: split at their folds
    /// first, then evenly; tiles joined as `join` says.
    panels: []const @import("space_list.zig").RefOf(model.Face) = &.{},
    join: Join = .overlap,
    /// How far a tile reaches under its neighbour to the right and below,
    /// mm (`join` overlap).
    overlap: measure.Length = measure.mm(10),
    /// An article printed as a booklet (plan 10): its pages two to a
    /// side, bound as `binding` says; `paper` its paper's thickness, mm,
    /// for a saddle-stitched booklet's creep (inner sheets' pages moved
    /// toward the fold so the fore edges trim even).
    article: @import("space_list.zig").RefOf(model.Article) = .{},
    binding: Binding = .saddle_stitch,
    paper: measure.Length = measure.mm(0.1),

    /// The gutter used: its own, else none for a guillotine (cuts shared),
    /// twice the bleed for a cutter, twice the bleed and a lane for crop
    /// marks for scissors.
    pub fn gutterFor(i: Imposition) f64 {
        if (i.gutter >= 0) return i.gutter;
        return switch (i.method) {
            .guillotine => 0,
            .cutter => 2 * measure.mmOf(i.bleed),
            .scissors => 2 * measure.mmOf(i.bleed) + 3,
        };
    }

    /// The media's size as it is used.
    pub fn size(i: Imposition) geom.Point {
        return if (i.landscape) .{ .x = measure.mmOf(i.media.h), .y = measure.mmOf(i.media.w) } else .{ .x = measure.mmOf(i.media.w), .y = measure.mmOf(i.media.h) };
    }
};

/// Tabs on a cut (the owner, 2026-11-30): `per_piece` bridges `width` mm
/// wide spaced evenly round each closed path cut (none: 0). Kept as data
/// on the cut paths (`produce.CutPath.tabs`), so a toolpath stage can read
/// where they are, as well as drawn as breaks in the cut's file.
pub const Tabs = struct {
    per_piece: u32 = 0,
    width: measure.Length = measure.mm(0.5),
};

/// How a sheet printed before it is cut is registered to the cutter: the
/// marks printed on it, which the cutter's camera finds. An input to the
/// plan's files (`produce.marksFor` chooses it), so a cutter's profile can
/// later give its own scheme and the area it accepts.
pub const MarkScheme = struct {
    kind: enum { none, corners } = .corners,
    /// A mark's size across, mm.
    size: f64 = 5,
    /// Clear between the part's box and its marks, mm.
    clear: f64 = 5,
};

/// How a plan's filament prints are sliced (Mnemopyx, 2026-12-28: "I use
/// Bambu Studio. We'll start with CLI integration for Bambu and Orca"):
/// which slicer, and its profiles by the names it gives them. They are the
/// slicer's, not the document's; empty: those it has selected.
pub const Slicing = struct {
    slicer: Slicer = .any,
    printer: []const u8 = "",
    process: []const u8 = "",
    filament: []const u8 = "",

    pub const Slicer = enum { any, bambu, orca, prusa };
};

pub const Plan = struct {
    id: ObjectId = .none,
    name: []const u8,
    /// The most curves may stray when made into straight pieces (meshes,
    /// toolpaths, drawing), mm: the owner's default 0.05, finer for fine
    /// work. Checks take a tenth of the process's narrowest band where
    /// that is finer still.
    tolerance: f64 = 0.05,
    parts: []const Part = &.{},
    /// In the order they are done.
    operations: []const Operation = &.{},
    /// How large the sheets of its materials are; a material not here: not
    /// said.
    stock: []const Stock = &.{},
    slicing: Slicing = .{},

    /// The sheet of material `material`; null: not said.
    pub fn stockOf(p: Plan, material: ObjectId) ?Stock {
        if (material == .none) return null;
        for (p.stock) |s| if (model.refId(s.material) == material) return s;
        return null;
    }

    pub fn part(p: Plan, panel: ObjectId) ?Part {
        for (p.parts) |pt| if (model.refId(pt.panel) == panel) return pt;
        return null;
    }

    /// Whether the plan's operations (those `ops` marks, by index; null:
    /// all) make stackup layer `layer` of panel `panel`, and the colour
    /// they give it: the last that gives one.
    pub fn makes(p: Plan, panel: ObjectId, layer: []const u8, ops: ?[]const bool) struct { made: bool, colour: ?Finish = null } {
        var made = false;
        var colour: ?Finish = null;
        for (p.operations, 0..) |op, k| {
            if (ops) |mask| if (k >= mask.len or !mask[k]) continue;
            for (op.targets) |t| {
                if (model.refId(t.panel) != panel or !std.mem.eql(u8, t.layer, layer)) continue;
                made = true;
                if (t.colour) |c| colour = c;
            }
        }
        return .{ .made = made, .colour = colour };
    }

    /// Whether operation `k` works on panel `panel` at all.
    pub fn touches(p: Plan, k: usize, panel: ObjectId) bool {
        for (p.operations[k].targets) |t| if (model.refId(t.panel) == panel) return true;
        return false;
    }
};

/// Something about a plan worth a second look; never a refusal.
pub const Warning = struct {
    kind: enum {
        /// A part names no material.
        no_material,
        /// An operation's process cannot work (or works poorly) a part's
        /// material; `why` says why.
        unsuited,
        /// An operation gives a colour its process cannot give on that
        /// material.
        colour_unavailable,
        /// Marking or engraving a part after it was cut free: it may
        /// move. (Engrave first, then cut.)
        mark_after_cut,
        /// An operation works on a panel that is not one of the plan's
        /// parts, or on a stackup layer the panel does not have.
        no_such_target,
        /// A stackup layer of a part that no operation makes.
        unmade_layer,
        /// The part is thicker than the process can cut through (for a
        /// blade cutter: or than its most passes reach).
        too_thick,
        /// A blade cutter's operation has fewer passes than the part's
        /// thickness takes; `passes` says how many.
        few_passes,
        /// A cutter works on a layer that goes only part of the way down
        /// (a pocket): it would cut it right through.
        cut_through,
        /// The operation's process profile is not the document's.
        no_process,
        /// A part or printed object larger than the machine's bed (`size`,
        /// `room`), or that it holds only turned a quarter, or taller than
        /// it builds.
        too_big,
        only_turned,
        too_tall,
        /// Parts that lie further apart, or are larger, than their
        /// material's sheet.
        off_sheet,
        /// A sheet larger than the bed of the machine that takes it.
        sheet_too_big,
        /// A face or area finished otherwise than the rest (`spot`, by name
        /// in `layer`) that is no longer there.
        finish_gone,
        /// One that lies on the bed or faces down.
        finish_down,
    },
    operation: ?usize = null,
    /// The panel it is about.
    panel: ObjectId = .none,
    layer: []const u8 = "",
    why: []const u8 = "",
    /// The passes it takes (few_passes).
    passes: u32 = 0,
    /// Which of its finish's `spots` (finish_gone, finish_down).
    spot: usize = 0,
    /// What is too big, and what it has to go in, mm.
    size: [3]f64 = @splat(0),
    room: [3]f64 = @splat(0),
};

/// Layer `l` of panel `panel` as an operation of process `kind` on `mat`
/// makes it: in its own colour where the process gives that; else the
/// nearest of the filaments (a print), or the first mark the process gives.
/// What is cut away has no colour.
pub fn targetOf(a: Allocator, kind: ?process.Kind, mat: ?Material, panel: @FieldType(Target, "panel"), l: model.FabLayer) Allocator.Error!Target {
    const own: Finish = switch (l.op) {
        .add, .inlay => |c| c,
        .subtract => return .{ .panel = panel, .layer = l.name },
    };
    const can: []const Finish = if (kind != null and mat != null) try results(a, kind.?, mat.?) else &.{};
    if (can.len == 0) return .{ .panel = panel, .layer = l.name };
    for (can) |c| if (std.mem.eql(u8, c.name, own.name)) return .{ .panel = panel, .layer = l.name, .colour = c };
    var best = can[0];
    if (kind == .fdm) for (can[1..]) |c| if (apart(c.color, own.color) < apart(best.color, own.color)) {
        best = c;
    };
    return .{ .panel = panel, .layer = l.name, .colour = best };
}

/// How far apart two colours are, for choosing the nearest.
fn apart(x: @FieldType(Finish, "color"), y: @FieldType(Finish, "color")) i32 {
    var sum: i32 = 0;
    inline for (.{ "r", "g", "b" }) |c| {
        const d = @as(i32, @field(x, c)) - @as(i32, @field(y, c));
        sum += d * d;
    }
    return sum;
}

/// What an operation of profile `prof` in plan `p` works on before anyone
/// says: of the parts whose material suits it, the layers no operation
/// makes yet that a process of its kind is for. A printer takes all it can
/// print (not ink's skin, thinner than its layers), a cutter the outlines
/// and what goes right through; what is engraved or printed on is a choice,
/// so nothing.
pub fn defaultTargets(a: Allocator, m: *const model.Model, p: Plan, prof: process.Profile) Allocator.Error![]const Target {
    var out: std.ArrayList(Target) = .empty;
    const kind = prof.kind();
    for (p.parts) |pt| {
        const pi = m.panelIndex(model.refId(pt.panel)) orelse continue;
        const mat: ?Material = if (m.materialIndex(model.refId(pt.material))) |mi| m.materials.items[mi].material else null;
        if (mat) |x| if (fit(kind, x).fit == .no) continue;
        for (m.panels.items[pi].part.fab.layers) |l| {
            if (madeIn(p, pt, l.name)) continue;
            const takes = switch (kind) {
                .fdm => l.op == .subtract or l.depth == null or model.measure.mmOf(l.depth.?) >= model.measure.mmOf(prof.params.fdm.layer_height) / 2,
                .pcb => true,
                .laser_cut, .waterjet, .blade_cut => l.source == .edge or (l.op == .subtract and l.depth == null),
                .laser_engrave, .print => false,
            };
            if (takes) try out.append(a, try targetOf(a, kind, mat, pt.panel, l));
        }
    }
    return out.items;
}

/// Plan `after`'s operations, a part's material or an operation's process
/// having changed since `before`: one still making just what its process
/// took by itself (`defaultTargets`), or nothing, takes what it now would;
/// another keeps its layers, a colour that can no longer be given replaced;
/// one named after its process is named after the new one. `a` keeps it.
pub fn followed(a: Allocator, m: *const model.Model, before: Plan, after: Plan) Allocator.Error![]const Operation {
    const ops = try a.dupe(Operation, after.operations);
    for (ops, 0..) |*op, k| {
        if (k >= before.operations.len) continue;
        const now = m.profileById(model.refId(op.process)) orelse continue;
        const was = m.profileById(model.refId(before.operations[k].process));
        if (was) |w| if (std.mem.eql(u8, op.name, w.kind().label())) {
            op.name = now.kind().label();
        };
        const own = if (was) |w| try defaultTargets(a, m, try without(a, before, k), w.*) else &.{};
        if (op.targets.len == 0 or sameLayers(own, op.targets)) {
            op.targets = try defaultTargets(a, m, try without(a, after, k), now.*);
            continue;
        }
        const targets = try a.dupe(Target, op.targets);
        for (targets) |*t| {
            const c = t.colour orelse continue;
            const pt = after.part(model.refId(t.panel)) orelse continue;
            const mat = m.materials.items[m.materialIndex(model.refId(pt.material)) orelse continue].material;
            const kept = for (try results(a, now.kind(), mat)) |x| {
                if (std.mem.eql(u8, x.name, c.name)) break true;
            } else false;
            if (kept) continue;
            const pi = m.panelIndex(model.refId(t.panel)) orelse continue;
            for (m.panels.items[pi].part.fab.layers) |l| if (std.mem.eql(u8, l.name, t.layer)) {
                t.* = try targetOf(a, now.kind(), mat, t.panel, l);
            };
        }
        op.targets = targets;
    }
    return ops;
}

/// `p`, its operation `k` making nothing.
fn without(a: Allocator, p: Plan, k: usize) Allocator.Error!Plan {
    const ops = try a.dupe(Operation, p.operations);
    ops[k].targets = &.{};
    var out = p;
    out.operations = ops;
    return out;
}

fn sameLayers(x: []const Target, y: []const Target) bool {
    if (x.len != y.len) return false;
    for (x) |t| {
        for (y) |u| {
            if (t.panel.eql(u.panel) and std.mem.eql(u8, t.layer, u.layer)) break;
        } else return false;
    }
    return true;
}

/// Whether some operation of `p` makes layer `layer` of part `pt`.
fn madeIn(p: Plan, pt: Part, layer: []const u8) bool {
    for (p.operations) |op| for (op.targets) |t| {
        if (t.panel.eql(pt.panel) and std.mem.eql(u8, t.layer, layer)) return true;
    };
    return false;
}

/// What is worth a second look in plan `p` of model `m`.
pub fn warnings(a: Allocator, m: *const model.Model, p: Plan) Allocator.Error![]const Warning {
    var out: std.ArrayList(Warning) = .empty;
    for (p.parts) |pt| {
        if (m.materialIndex(model.refId(pt.material)) == null) try out.append(a, .{ .kind = .no_material, .panel = model.refId(pt.panel) });
    }
    for (p.operations, 0..) |op, oi| {
        const prof = m.profileById(model.refId(op.process)) orelse {
            try out.append(a, .{ .kind = .no_process, .operation = oi });
            continue;
        };
        const kind = prof.kind();
        for (op.targets) |t| {
            const pt = p.part(model.refId(t.panel)) orelse {
                try out.append(a, .{ .kind = .no_such_target, .operation = oi, .panel = model.refId(t.panel) });
                continue;
            };
            const pi = m.panelIndex(model.refId(t.panel)) orelse {
                try out.append(a, .{ .kind = .no_such_target, .operation = oi, .panel = model.refId(t.panel) });
                continue;
            };
            const fab = m.panels.items[pi].part.fab;
            const has_layer = for (fab.layers) |l| {
                if (std.mem.eql(u8, l.name, t.layer)) break true;
            } else false;
            if (kind.cuts()) for (fab.layers) |l| {
                if (l.op == .subtract and l.depth != null and std.mem.eql(u8, l.name, t.layer))
                    try out.append(a, .{ .kind = .cut_through, .operation = oi, .panel = model.refId(t.panel), .layer = t.layer });
            };
            if (!has_layer) try out.append(a, .{ .kind = .no_such_target, .operation = oi, .panel = model.refId(t.panel), .layer = t.layer });
            const mi = m.materialIndex(model.refId(pt.material)) orelse continue;
            const mat = m.materials.items[mi].material;
            const f = fit(kind, mat);
            if (f.fit != .good) try out.append(a, .{ .kind = .unsuited, .operation = oi, .panel = model.refId(t.panel), .layer = t.layer, .why = f.why });
            if (t.colour) |col| {
                const can = try results(a, kind, mat);
                const ok = for (can) |c| {
                    if (std.mem.eql(u8, c.name, col.name)) break true;
                } else false;
                if (!ok) try out.append(a, .{ .kind = .colour_unavailable, .operation = oi, .panel = model.refId(t.panel), .layer = t.layer });
            }
            const thickest: ?f64 = switch (prof.params) {
                .laser_cut => |l| model.measure.mmOf(l.max_thickness),
                .waterjet => |w| model.measure.mmOf(w.max_thickness),
                .blade_cut => |b_| blk: {
                    const b = model.measure.plain(b_);
                    break :blk @min(b.max_thickness, b.depth_per_pass * @as(f64, @floatFromInt(b.max_passes)));
                },
                else => null,
            };
            if (thickest) |th| if (fab.thicknessMm() > th + 1e-9) try out.append(a, .{ .kind = .too_thick, .operation = oi, .panel = model.refId(t.panel) });
            if (prof.params == .blade_cut and !(fab.thicknessMm() > thickest.? + 1e-9)) {
                const need = prof.params.blade_cut.passes(fab.thicknessMm());
                // Once for the operation and part, whatever layers it takes.
                const said = for (out.items) |w| {
                    if (w.kind == .few_passes and w.operation == oi and w.panel == model.refId(t.panel)) break true;
                } else false;
                if (op.passes < need and !said) try out.append(a, .{ .kind = .few_passes, .operation = oi, .panel = model.refId(t.panel), .passes = need });
            }
            // Marked after this part was cut free by an earlier operation.
            if (!kind.cuts()) for (p.operations[0..oi]) |earlier| {
                const ep = m.profileById(model.refId(earlier.process)) orelse continue;
                if (!ep.kind().cuts()) continue;
                const same = for (earlier.targets) |et| {
                    if (et.panel.eql(t.panel)) break true;
                } else false;
                if (same) {
                    try out.append(a, .{ .kind = .mark_after_cut, .operation = oi, .panel = model.refId(t.panel), .layer = t.layer });
                    break;
                }
            };
        }
    }
    // Every part's stackup layers made by some operation.
    for (p.parts) |pt| {
        const pi = m.panelIndex(model.refId(pt.panel)) orelse continue;
        for (m.panels.items[pi].part.fab.layers) |l| {
            const made = made: {
                for (p.operations) |op| for (op.targets) |t| {
                    if (t.panel.eql(pt.panel) and std.mem.eql(u8, t.layer, l.name)) break :made true;
                };
                break :made false;
            };
            if (!made) try out.append(a, .{ .kind = .unmade_layer, .panel = model.refId(pt.panel), .layer = l.name });
        }
    }
    return out.items;
}

const testing = std.testing;

test "what fits a bed, a build volume and a sheet" {
    const room: [3]f64 = .{ 250, 210, 200 };
    try testing.expectEqual(Fits.yes, fits(.{ 250, 210, 200 }, room));
    try testing.expectEqual(Fits.turned, fits(.{ 205, 240, 10 }, room));
    try testing.expectEqual(Fits.too_big, fits(.{ 240, 240, 10 }, room));
    try testing.expectEqual(Fits.too_tall, fits(.{ 205, 240, 201 }, room));
    try testing.expectEqualStrings("A4", stock_sizes[(Stock{ .w = measure.mm(297), .h = measure.mm(210) }).named().?].name);
    try testing.expectEqual(null, (Stock{ .w = measure.mm(301), .h = measure.mm(210) }).named());
}

test "the library: sound materials; what fits what" {
    for (library) |m| try testing.expect(m.valid());
    const pla = libraryMaterial("PLA").?;
    const alu = libraryMaterial("Aluminium 5052, black anodised").?;
    const birch = libraryMaterial("Birch plywood").?;
    try testing.expectEqual(Fit.good, fit(.fdm, pla).fit);
    try testing.expectEqual(Fit.no, fit(.fdm, alu).fit);
    try testing.expectEqual(Fit.no, fit(.laser_cut, alu).fit);
    try testing.expectEqual(Fit.good, fit(.waterjet, alu).fit);
    try testing.expectEqual(Fit.good, fit(.laser_engrave, alu).fit);
    try testing.expectEqual(Fit.good, fit(.laser_cut, birch).fit);
}

test "what a process gives on a material: anodising bared, wood charred, filaments as loaded, cuts nothing" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const alu = try results(a, .laser_engrave, libraryMaterial("Aluminium 5052, black anodised").?);
    try testing.expectEqual(1, alu.len);
    try testing.expectEqualStrings("bare aluminium", alu[0].name);
    const lam = try results(a, .laser_engrave, libraryMaterial("Engraving laminate, black over white").?);
    try testing.expectEqualStrings("white", lam[0].name);
    try testing.expectEqual(2, (try results(a, .laser_engrave, libraryMaterial("Birch plywood").?)).len);
    try testing.expectEqual(7, (try results(a, .fdm, libraryMaterial("PLA").?)).len);
    try testing.expectEqual(0, (try results(a, .waterjet, libraryMaterial("Stainless steel 304").?)).len);
}

test "a plan's operations take what their process is for, and follow a change of it" {
    var m: model.Model = .init(testing.allocator);
    defer m.deinit();
    const c = try m.startCanvas(.mm);
    const pi = try m.addShape(c, .none, .rect, .{ .x0 = 0, .y0 = 0, .x1 = 40, .y1 = 30 }, 4);
    m.panels.items[pi].part.on = true;
    const sheet = &@import("fab.zig").padLayers(m.panels.items[pi].part.fab);
    const pocket: model.FabLayer = .{ .name = "Pocket", .source = .cutouts, .depth = model.measure.mm(1), .op = .subtract };
    try m.setPanelFab(pi, .{ .thickness = m.panels.items[pi].part.fab.thickness, .layers = sheet ++ &[_]model.FabLayer{pocket} });
    const pla = try m.addMaterial(libraryMaterial("PLA").?);
    const birch = try m.addMaterial(libraryMaterial("Birch plywood").?);
    const fdm = try m.addProcess(process.builtin("Generic FDM, 0.4 mm nozzle").?);
    const laser = try m.addProcess(process.builtin("Generic CO2 laser cutter").?);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p: Plan = .{
        .name = "Plan1",
        .parts = &.{.{ .panel = m.refFor(model.Face, m.panels.items[pi].id), .material = m.refFor(DocMaterial, pla) }},
        .operations = &.{.{ .name = process.Kind.fdm.label(), .process = m.refFor(model.Process, fdm) }},
    };
    // A print: the pad, the holes and the pocket; not ink's skin.
    p.operations = try followed(a, &m, p, p);
    try testing.expectEqual(3, p.operations[0].targets.len);
    // The stock's own colour is no filament: the nearest is.
    try testing.expectEqualStrings("white", p.operations[0].targets[0].colour.?.name);
    // Cut from birch instead: the outline and the holes, not the pocket.
    var n = p;
    n.parts = &.{.{ .panel = p.parts[0].panel, .material = m.refFor(DocMaterial, birch) }};
    n.operations = &.{.{ .name = p.operations[0].name, .process = m.refFor(model.Process, laser), .targets = p.operations[0].targets }};
    // (Cut as it was, the pocket would go right through.)
    const said = for (try warnings(a, &m, n)) |w| {
        if (w.kind == .cut_through) break true;
    } else false;
    try testing.expect(said);
    n.operations = try followed(a, &m, p, n);
    try testing.expectEqualStrings(process.Kind.laser_cut.label(), n.operations[0].name);
    try testing.expectEqual(2, n.operations[0].targets.len);
    try testing.expectEqual(null, n.operations[0].targets[0].colour);
}
