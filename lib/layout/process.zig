//! Manufacturing process profiles: how a part is made, and what that way
//! of making can hold, for the manufacture stage's checks (decided
//! 2026-11-16: the design describes the ideal; the checks say where it is
//! out of a process's reach, pass, marginal or fail, never changing it).
//!
//! Two levels: a class (additive, subtractive, formed, finishing), which
//! says what the process does to material, and a process within it (FDM;
//! laser cutting, engraving and marking; waterjet), whose parameters a
//! profile sets: one machine and setting, "Generic FDM, 0.2 mm nozzle". A
//! profile's limits come from its parameters unless it overrides them.
//!
//! A document keeps the profiles its panels are made with, so a file is
//! whole on its own; the built-ins here are where they start.

const measure = @import("measure.zig");
const Length = measure.Length;
const Angle = measure.Angle;
const std = @import("std");

pub const Class = enum {
    /// Material laid down where it is wanted: FDM, SLA.
    additive,
    /// Material cut away: milling, laser engraving.
    subtractive,
    /// Material shaped: moulding, forming.
    formed,
    /// A surface applied to a part: pad, screen or UV printing, anodising.
    finishing,

    pub fn label(c: Class) []const u8 {
        return switch (c) {
            .additive => "Additive",
            .subtractive => "Subtractive",
            .formed => "Formed",
            .finishing => "Finishing",
        };
    }
};

/// The processes Graven knows, each in its class.
pub const Kind = enum {
    /// Fused deposition: filament extruded through a nozzle, layer by
    /// layer; colours from more than one filament.
    fdm,
    /// A laser cutting through sheet along a path (a CO2 laser's: polymers,
    /// wood, paper; not metal).
    laser_cut,
    /// A laser engraving or marking a surface: removing a little of it, or
    /// changing its colour (anodising bared, wood charred, a laminate's
    /// core shown).
    laser_engrave,
    /// A waterjet cutting through sheet or plate of nearly anything.
    waterjet,
    /// Printing in full colour onto a sheet's face (a flatbed UV or inkjet
    /// printer), before its parts are cut from it: images printed past
    /// the cut by their bleed, registered to the cutter by marks.
    print,
    /// A digital craft cutter's blade cutting sheet on a mat (a drag knife,
    /// a steered knife or a rotary wheel): paper, card, vinyl, thin board.
    /// The blade parts the material rather than taking it out, so it has
    /// no kerf to speak of; what limits it is how the blade is turned.
    blade_cut,
    /// A printed circuit board made by a board house (the owner,
    /// 2026-12-09: a Eurorack panel made as a PCB): the outline milled,
    /// holes drilled, copper etched, solder mask and silkscreen printed.
    /// Graven writes the house's files (Gerber, Excellon).
    pcb,

    pub fn class(k: Kind) Class {
        return switch (k) {
            .fdm => .additive,
            .laser_cut, .laser_engrave, .waterjet, .blade_cut, .pcb => .subtractive,
            .print => .finishing,
        };
    }

    pub fn label(k: Kind) []const u8 {
        return switch (k) {
            .fdm => "FDM (fused deposition)",
            .laser_cut => "Laser cutting",
            .laser_engrave => "Laser engraving and marking",
            .waterjet => "Waterjet cutting",
            .print => "Printing (flatbed UV or inkjet)",
            .blade_cut => "Blade cutting (digital craft cutter)",
            .pcb => "PCB (board fabrication service)",
        };
    }

    /// Whether it prints on, cuts or marks a sheet laid on its bed, which
    /// has a size of its own.
    pub fn takesSheets(k: Kind) bool {
        return k != .fdm and k != .pcb;
    }

    /// Whether it cuts parts free (through the stock).
    pub fn cuts(k: Kind) bool {
        return k == .laser_cut or k == .waterjet or k == .blade_cut;
    }
};

/// FDM's settings: the machine's, and the print's.
pub const Fdm = struct {
    /// Nozzle diameter, mm.
    nozzle: Length = measure.mm(0.4),
    /// Extrusion line width, mm: what one wall is.
    line_width: Length = measure.mm(0.42),
    /// Layer height, mm, and the first layer's.
    layer_height: Length = measure.mm(0.2),
    first_layer: Length = measure.mm(0.2),
    /// How many filaments (colours) one print can use: an AMS's four.
    slots: u32 = 4,
    /// The furthest a face may lean from the vertical and still be held by
    /// the layer under it, degrees; and the longest line it lays across a
    /// gap, held at both ends (`overhang.zig`).
    steepest_overhang: Angle = measure.deg(45),
    longest_bridge: Length = measure.mm(10),
    /// The build volume, mm: across, deep, high.
    build: [3]Length = .{ measure.mm(256), measure.mm(256), measure.mm(256) },
};

/// A laser cutter's settings.
pub const LaserCut = struct {
    /// The width the beam takes out, mm.
    kerf: Length = measure.mm(0.15),
    /// The beam's spot, mm: the finest detail it draws.
    spot: Length = measure.mm(0.1),
    /// The thickest sheet it cuts through, mm.
    max_thickness: Length = measure.mm(6),
    /// Its bed, mm: across, deep.
    bed: [2]Length = .{ measure.mm(600), measure.mm(400) },
};

/// A laser engraver's (or marker's) settings.
pub const LaserEngrave = struct {
    spot: Length = measure.mm(0.1),
    /// How deep one pass takes it, mm, in a typical material.
    depth_per_pass: Length = measure.mm(0.1),
    bed: [2]Length = .{ measure.mm(600), measure.mm(400) },
};

/// A waterjet's settings.
pub const Waterjet = struct {
    kerf: Length = measure.mm(0.9),
    max_thickness: Length = measure.mm(100),
    bed: [2]Length = .{ measure.mm(1500), measure.mm(3000) },
};

/// A flatbed printer's settings.
pub const Print = struct {
    /// Dots per inch it prints at.
    dpi: f64 = 600,
    /// The finest line it holds, mm.
    min_line: Length = measure.mm(0.1),
    /// How far its print may land from where it was meant, mm: what a
    /// bleed must cover.
    registration: Length = measure.mm(0.5),
    bed: [2]Length = .{ measure.mm(600), measure.mm(900) },
};

/// How a blade cutter's blade is turned (design 2026-11-30, "Blade
/// cutting" in the blueprint).
pub const Blade = enum {
    /// A swivel knife trailing its axis by a tip offset: the material
    /// turns it.
    drag,
    /// A knife the machine turns while it is in the material: thick card
    /// and chipboard, in several passes.
    steered,
    /// A rolling wheel, steered: fabric and felt.
    rotary,
    /// An industrial knife that lifts, turns to the new heading and
    /// plunges.
    tangential,

    pub fn label(b: Blade) []const u8 {
        return switch (b) {
            .drag => "Drag knife",
            .steered => "Steered knife",
            .rotary => "Rotary wheel",
            .tangential => "Tangential knife",
        };
    }
};

/// What a blade does where a path turns more than the corner angle.
pub const Corner = enum {
    /// Runs on past the corner by the tip offset and sweeps an arc of that
    /// radius about it to the new heading (a drag knife's).
    swing,
    /// Runs past the corner by the overcut before the next side starts.
    overcut,
    /// Lifts, turns to the new heading and plunges.
    lift,

    pub fn label(c: Corner) []const u8 {
        return switch (c) {
            .swing => "Swing",
            .overcut => "Overcut",
            .lift => "Lift",
        };
    }
};

/// A blade cutter's settings. Lengths in mm; the mat and the printable
/// area across by deep.
pub const BladeCut = struct {
    blade: Blade = .drag,
    /// How far a drag knife's tip trails its swivel axis, mm (0 for a
    /// blade the machine turns).
    tip_offset: Length = measure.mm(0.25),
    corner: Corner = .swing,
    /// Turns sharper than this, degrees, get the corner handling.
    corner_angle: Angle = measure.deg(10),
    /// How far a closed loop runs past its start, and an overcut corner
    /// past its point, mm.
    overcut: Length = measure.mm(0.5),
    /// What one pass cuts through, mm.
    depth_per_pass: Length = measure.mm(0.5),
    /// The most passes it makes.
    max_passes: u32 = 4,
    /// The thickest material it takes, mm.
    max_thickness: Length = measure.mm(1.0),
    /// Its mat's cut area, mm: 305 × 305 (12 × 12 in), or 305 × 610.
    mat: [2]Length = .{ measure.mm(305), measure.mm(305) },
    /// The largest area its mark reader accepts for print then cut, mm
    /// (inside the marks, on a Letter page).
    printable: [2]Length = .{ measure.mm(171.5), measure.mm(235) },
    /// How far a cut may land from the printed artwork, mm.
    registration: Length = measure.mm(0.5),

    /// The passes material `thickness` mm thick takes.
    pub fn passes(b: BladeCut, thickness: f64) u32 {
        if (!(thickness > 0)) return 1;
        return @max(1, @as(u32, @intFromFloat(@ceil(thickness / measure.mmOf(b.depth_per_pass) - 1e-9))));
    }
};

/// A board house's limits (generic: what the common low-cost services
/// take on two-layer FR-4). Lengths in mm.
pub const Pcb = struct {
    /// The thinnest silkscreen line and the shortest silkscreen text
    /// (cap height) it prints legibly.
    min_silk_line: Length = measure.mm(0.15),
    min_silk_text: Length = measure.mm(1.0),
    /// The smallest and the largest hole it drills; larger round holes
    /// are milled with the outline.
    min_drill: Length = measure.mm(0.3),
    max_drill: Length = measure.mm(6.35),
    /// How far copper keeps from the board's edge and from holes.
    copper_clearance: Length = measure.mm(0.3),
    /// How far the mask opens round a hole or an exposed area.
    mask_expansion: Length = measure.mm(0.05),
    /// The narrowest web of mask it leaves between two openings.
    min_mask_web: Length = measure.mm(0.1),
    /// The copper ring round a plated hole, both sides, mm wide.
    plated_ring: Length = measure.mm(1.0),
    /// The largest board it makes, mm.
    max_board: [2]Length = .{ measure.mm(500), measure.mm(500) },
};

pub const Params = union(Kind) {
    fdm: Fdm,
    laser_cut: LaserCut,
    laser_engrave: LaserEngrave,
    waterjet: Waterjet,
    print: Print,
    blade_cut: BladeCut,
    pcb: Pcb,
};

/// A limit on a measure where less is worse (a stroke's width, a gap, a
/// cap height): at or above `pass` passes; below `fail` fails; between,
/// marginal.
pub const Band = struct {
    pass: f64,
    fail: f64,

    pub const Verdict = enum { pass, marginal, fail };

    pub fn judge(b: Band, value: f64) Verdict {
        if (value >= b.pass) return .pass;
        if (value < b.fail) return .fail;
        return .marginal;
    }

    pub fn valid(b: Band) bool {
        return b.fail >= 0 and b.pass >= b.fail;
    }
};

/// What a profile's checks measure against.
pub const Limits = struct {
    /// A stroke's width (a legend's ink, a wall).
    stroke: Band,
    /// A gap's width (between strokes, inside a counter).
    gap: Band,
    /// A legend's cap height.
    cap: Band,
    /// An inlay or a cut is a whole number of layers this high, at least
    /// this many of them; null where the process has no layers.
    layer: ?f64,
    min_layers: u32,
    /// The most colours one part may have; the build volume.
    colours: u32,
    build: [3]f64,
    /// A cutter's limits on its cut paths (null where it does not cut, or
    /// the measure does not limit it): the angle of a sharp point,
    /// degrees; the tightest curve, mm (radius); the smallest closed cut,
    /// mm (inscribed diameter); a free piece's area, mm².
    corner: ?Band = null,
    radius: ?Band = null,
    hole: ?Band = null,
    piece: ?Band = null,
};

pub const Profile = struct {
    name: []const u8,
    params: Params,
    /// Overrides of the limits the parameters give.
    stroke: ?Band = null,
    gap: ?Band = null,
    cap: ?Band = null,

    pub fn kind(p: Profile) Kind {
        return std.meta.activeTag(p.params);
    }

    pub fn class(p: Profile) Class {
        return p.kind().class();
    }

    /// The limits: from the parameters, each overridden where the profile
    /// says so.
    pub fn limits(p: Profile) Limits {
        return p.limitsAt(null);
    }

    /// The limits for material `thickness` mm thick (null: the process's
    /// own nominal; only a blade cutter's depend on it).
    pub fn limitsAt(p: Profile, thickness: ?f64) Limits {
        var l = derivedAt(p.params, thickness);
        if (p.stroke) |b| l.stroke = b;
        if (p.gap) |b| l.gap = b;
        if (p.cap) |b| l.cap = b;
        return l;
    }

    /// Whether its settings can be made with: positive sizes, bands in
    /// order.
    pub fn valid(p: Profile) bool {
        switch (p.params) {
            .fdm => |f_| {
                const f = measure.plain(f_);
                if (!(f.nozzle > 0) or !(f.line_width > 0) or !(f.layer_height > 0) or !(f.first_layer > 0)) return false;
                if (f.slots == 0) return false;
                if (!(f.steepest_overhang >= 0 and f.steepest_overhang < 90) or !(f.longest_bridge >= 0)) return false;
                for (f.build) |b| if (!(b > 0)) return false;
            },
            .laser_cut => |l_| {
                const l = measure.plain(l_);
                if (!(l.kerf > 0) or !(l.spot > 0) or !(l.max_thickness > 0)) return false;
                for (l.bed) |b| if (!(b > 0)) return false;
            },
            .laser_engrave => |l_| {
                const l = measure.plain(l_);
                if (!(l.spot > 0) or !(l.depth_per_pass > 0)) return false;
                for (l.bed) |b| if (!(b > 0)) return false;
            },
            .waterjet => |w_| {
                const w = measure.plain(w_);
                if (!(w.kerf > 0) or !(w.max_thickness > 0)) return false;
                for (w.bed) |b| if (!(b > 0)) return false;
            },
            .print => |pr_| {
                const pr = measure.plain(pr_);
                if (!(pr.dpi > 0) or !(pr.min_line > 0) or !(pr.registration >= 0)) return false;
                for (pr.bed) |b| if (!(b > 0)) return false;
            },
            .blade_cut => |b_| {
                const b = measure.plain(b_);
                if (!(b.tip_offset >= 0) or !(b.overcut >= 0) or !(b.depth_per_pass > 0) or !(b.max_thickness > 0)) return false;
                if (!(b.corner_angle >= 0 and b.corner_angle < 180) or !(b.registration >= 0) or b.max_passes == 0) return false;
                for (b.mat) |x| if (!(x > 0)) return false;
                for (b.printable) |x| if (!(x > 0)) return false;
            },
            .pcb => |c_| {
                const c = measure.plain(c_);
                if (!(c.min_silk_line > 0) or !(c.min_silk_text > 0) or !(c.min_drill > 0) or !(c.max_drill >= c.min_drill)) return false;
                if (!(c.copper_clearance >= 0) or !(c.mask_expansion >= 0) or !(c.min_mask_web >= 0)) return false;
                for (c.max_board) |x| if (!(x > 0)) return false;
            },
        }
        for ([_]?Band{ p.stroke, p.gap, p.cap }) |b| if (b) |x| if (!x.valid()) return false;
        return true;
    }
};

/// The limits a process's parameters give. FDM: a stroke passes at a
/// line's width (one wall) and fails below half the nozzle (what a slicer
/// can still lay as a thin wall); a gap passes at the nozzle's width and
/// fails below half of it; a cap height passes at 3.75 nozzles (1.5 mm
/// with 0.4) and fails below 2.5 (1.0 mm); inlays and cuts are whole
/// layers, two at least; as many colours as filament slots.
///
/// Cutting (laser, waterjet): a stroke is the material left between two
/// cuts (a web), passing at four kerfs and failing below two, as it
/// burns or bends; a gap is a slot, passing at two kerfs and failing
/// below one (it cannot be narrower than the cut); a cap height passes
/// at twenty kerfs (letters cut out) and fails below ten. Engraving: a
/// stroke or a gap passes at two spots and fails below one; a cap height
/// passes at ten spots and fails below five. Neither lays layers or
/// colours of its own: the material shows (one colour); the build is
/// its bed, as deep as the thickest stock (cutting) or a typical one.
///
/// Blade cutting (material t mm thick; a pass's depth where t is not
/// given): a web passes at max(1, 2t) and fails below max(0.5, t), as it
/// tears beside the blade; a slot passes at max(0.5, t) and fails below
/// 0.25 mm, its sliver dragged out; a cut-out letter's cap height passes
/// at max(5, 4t) and fails below max(3, 2t). The build is its mat.
pub fn derived(params: Params) Limits {
    return derivedAt(params, null);
}

/// As `derived`, for material `thickness` mm thick.
pub fn derivedAt(params: Params, thickness: ?f64) Limits {
    return switch (params) {
        .fdm => |f_| blk: {
            const f = measure.plain(f_);
            break :blk .{
            .stroke = .{ .pass = f.line_width, .fail = f.nozzle * 0.5 },
            .gap = .{ .pass = f.nozzle, .fail = f.nozzle * 0.5 },
            .cap = .{ .pass = f.nozzle * 3.75, .fail = f.nozzle * 2.5 },
            .layer = f.layer_height,
            .min_layers = 2,
            .colours = f.slots,
            .build = f.build,
            };
        },
        .laser_cut => |l_| blk: {
            const l = measure.plain(l_);
            // A hole narrower than the sheet is thick chars and tapers;
            // pieces smaller than 4 mm² fall through the bed.
            const t = thickness orelse 0;
            var c = cutting(l.kerf, l.bed, l.max_thickness);
            c.hole = .{ .pass = @max(4 * l.kerf, t), .fail = @max(2 * l.kerf, t / 2) };
            c.piece = .{ .pass = 4, .fail = 0 };
            break :blk c;
        },
        .waterjet => |w_| blk: {
            const w = measure.plain(w_);
            const t = thickness orelse 0;
            var c = cutting(w.kerf, w.bed, w.max_thickness);
            c.hole = .{ .pass = @max(3 * w.kerf, t), .fail = 1.5 * w.kerf };
            c.piece = .{ .pass = 25, .fail = 0 };
            break :blk c;
        },
        .laser_engrave => |l_| blk: {
            const l = measure.plain(l_);
            break :blk .{
            .stroke = .{ .pass = 2 * l.spot, .fail = l.spot },
            .gap = .{ .pass = 2 * l.spot, .fail = l.spot },
            .cap = .{ .pass = 10 * l.spot, .fail = 5 * l.spot },
            .layer = null,
            .min_layers = 0,
            .colours = 1,
            .build = .{ l.bed[0], l.bed[1], 50 },
            };
        },
        // A print: a line passes at twice the finest it holds; colours as
        // many as it mixes (shown as one: full colour).
        .print => |p_| blk: {
            const p = measure.plain(p_);
            break :blk .{
            .stroke = .{ .pass = 2 * p.min_line, .fail = p.min_line },
            .gap = .{ .pass = 2 * p.min_line, .fail = p.min_line },
            .cap = .{ .pass = 15 * p.min_line, .fail = 8 * p.min_line },
            .layer = null,
            .min_layers = 0,
            .colours = 1 << 24,
            .build = .{ p.bed[0], p.bed[1], 50 },
            };
        },
        // A board house: silkscreen lines and text pass at its minimums
        // and fail below two thirds of them; holes from its smallest
        // drill.
        .pcb => |c_| blk: {
            const c = measure.plain(c_);
            break :blk .{
            .stroke = .{ .pass = c.min_silk_line, .fail = c.min_silk_line * 2.0 / 3.0 },
            .gap = .{ .pass = c.min_silk_line, .fail = c.min_silk_line * 2.0 / 3.0 },
            .cap = .{ .pass = c.min_silk_text, .fail = c.min_silk_text * 0.8 },
            .layer = null,
            .min_layers = 0,
            .colours = 4,
            .build = .{ c.max_board[0], c.max_board[1], 3.2 },
            .hole = .{ .pass = c.min_drill, .fail = c.min_drill * 0.8 },
            };
        },
        .blade_cut => |b_| blk: {
            const b = measure.plain(b_);
            const t = thickness orelse @min(b.depth_per_pass, b.max_thickness);
            break :blk .{
                .stroke = .{ .pass = @max(1.0, 2 * t), .fail = @max(0.5, t) },
                .gap = .{ .pass = @max(0.5, t), .fail = 0.25 },
                .cap = .{ .pass = @max(5.0, 4 * t), .fail = @max(3.0, 2 * t) },
                .layer = null,
                .min_layers = 0,
                .colours = 1,
                .build = .{ b.mat[0], b.mat[1], b.max_thickness },
                // A drag knife tears a point sharper than 30°; a blade
                // turned by the machine, 20°.
                .corner = if (b.blade == .drag) .{ .pass = 30, .fail = 15 } else .{ .pass = 20, .fail = 10 },
                .radius = switch (b.blade) {
                    .drag => .{ .pass = 4 * b.tip_offset, .fail = 2 * b.tip_offset },
                    .steered, .tangential => .{ .pass = @max(1.0, 2 * t), .fail = t },
                    .rotary => .{ .pass = 5, .fail = 2.5 },
                },
                .hole = .{ .pass = @max(3.0, 3 * t), .fail = @max(1.5, 1.5 * t) },
                // Tiny pieces lift off the mat or are lost when weeding:
                // marginal, never failing.
                .piece = .{ .pass = 25, .fail = 0 },
            };
        },
    };
}

fn cutting(kerf: f64, bed: [2]f64, thickest: f64) Limits {
    return .{
        .stroke = .{ .pass = 4 * kerf, .fail = 2 * kerf },
        .gap = .{ .pass = 2 * kerf, .fail = kerf },
        .cap = .{ .pass = 20 * kerf, .fail = 10 * kerf },
        .layer = null,
        .min_layers = 0,
        .colours = 1,
        .build = .{ bed[0], bed[1], thickest },
    };
}

/// The profiles Graven starts from: generic FDM with the common nozzles,
/// each at its usual line width and a layer half the nozzle; generic laser
/// cutting, engraving and marking, and waterjet cutting, at their usual
/// kerfs and spots.
pub const builtins = [_]Profile{
    .{ .name = "Generic FDM, 0.2 mm nozzle", .params = .{ .fdm = .{ .nozzle = measure.mm(0.2), .line_width = measure.mm(0.22), .layer_height = measure.mm(0.1), .first_layer = measure.mm(0.1) } } },
    .{ .name = "Generic FDM, 0.4 mm nozzle", .params = .{ .fdm = .{} } },
    .{ .name = "Generic FDM, 0.6 mm nozzle", .params = .{ .fdm = .{ .nozzle = measure.mm(0.6), .line_width = measure.mm(0.62), .layer_height = measure.mm(0.3), .first_layer = measure.mm(0.3) } } },
    .{ .name = "Generic FDM, 0.8 mm nozzle", .params = .{ .fdm = .{ .nozzle = measure.mm(0.8), .line_width = measure.mm(0.82), .layer_height = measure.mm(0.4), .first_layer = measure.mm(0.4) } } },
    .{ .name = "Generic CO2 laser cutter", .params = .{ .laser_cut = .{} } },
    .{ .name = "Generic laser engraver", .params = .{ .laser_engrave = .{} } },
    .{ .name = "Generic fibre laser marker", .params = .{ .laser_engrave = .{ .spot = measure.mm(0.03), .depth_per_pass = measure.mm(0.01), .bed = .{ measure.mm(200), measure.mm(200) } } } },
    .{ .name = "Generic waterjet", .params = .{ .waterjet = .{} } },
    .{ .name = "Generic flatbed UV print, 600 dpi", .params = .{ .print = .{} } },
    .{ .name = "Generic office inkjet printer", .params = .{ .print = .{} } },
    .{ .name = "Generic drag-knife cutter", .params = .{ .blade_cut = .{} } },
    .{ .name = "Generic steered-knife cutter", .params = .{ .blade_cut = .{ .blade = .steered, .tip_offset = measure.mm(0), .corner = .lift, .corner_angle = measure.deg(25), .overcut = measure.mm(1.0), .depth_per_pass = measure.mm(0.2), .max_passes = 20, .max_thickness = measure.mm(2.4) } } },
    .{ .name = "Generic PCB service, 2-layer FR-4", .params = .{ .pcb = .{} } },
    .{ .name = "Generic rotary-blade cutter", .params = .{ .blade_cut = .{ .blade = .rotary, .tip_offset = measure.mm(0), .corner = .lift, .corner_angle = measure.deg(25), .overcut = measure.mm(0.5), .depth_per_pass = measure.mm(2.0), .max_passes = 1, .max_thickness = measure.mm(2.0) } } },
};

/// The built-in named `name`, or null.
pub fn builtin(name: []const u8) ?Profile {
    for (builtins) |p| if (std.mem.eql(u8, p.name, name)) return p;
    return null;
}

const testing = std.testing;

test "every built-in is sound, in its process's class; finer nozzles reach finer strokes" {
    for (builtins) |p| {
        try testing.expect(p.valid());
        try testing.expectEqual(p.kind().class(), p.class());
    }
    try testing.expectEqual(Class.additive, builtin("Generic FDM, 0.2 mm nozzle").?.class());
    try testing.expectEqual(Class.subtractive, builtin("Generic waterjet").?.class());
    try testing.expect(Kind.waterjet.cuts() and !Kind.laser_engrave.cuts());
    // A waterjet's slot fails below its 0.9 mm kerf; an engraver's line
    // passes at two 0.1 mm spots.
    try testing.expectEqual(0.9, builtin("Generic waterjet").?.limits().gap.fail);
    try testing.expectEqual(0.2, builtin("Generic laser engraver").?.limits().stroke.pass);
    const fine = builtin("Generic FDM, 0.2 mm nozzle").?.limits();
    const usual = builtin("Generic FDM, 0.4 mm nozzle").?.limits();
    try testing.expect(fine.stroke.pass < usual.stroke.pass);
    try testing.expectEqual(@as(?f64, 0.1), fine.layer);
    try testing.expectApproxEqAbs(1.5, usual.cap.pass, 1e-12);
    try testing.expectApproxEqAbs(1.0, usual.cap.fail, 1e-12);
}

test "a blade cutter: no kerf, bands from the material's thickness, passes to cut through" {
    const drag = builtin("Generic drag-knife cutter").?;
    const steered = builtin("Generic steered-knife cutter").?;
    try testing.expect(Kind.blade_cut.cuts());
    try testing.expectEqual(Class.subtractive, drag.class());
    // Thin card: a web passes at 1 mm; 2 mm board: at 4 mm, failing below 2.
    try testing.expectEqual(1.0, drag.limitsAt(0.3).stroke.pass);
    try testing.expectEqual(4.0, steered.limitsAt(2).stroke.pass);
    try testing.expectEqual(2.0, steered.limitsAt(2).stroke.fail);
    try testing.expectEqual(0.25, steered.limitsAt(2).gap.fail);
    try testing.expectEqual(@as(u32, 10), steered.params.blade_cut.passes(2));
    try testing.expectEqual(@as(u32, 8), steered.params.blade_cut.passes(1.5));
    try testing.expectEqual(@as(u32, 1), drag.params.blade_cut.passes(0.3));
    try testing.expectEqual(305.0, drag.limits().build[0]);
    // A drag knife's 0.25 mm offset: curves pass at 1 mm, fail below 0.5.
    try testing.expectEqual(1.0, drag.limits().radius.?.pass);
    try testing.expectEqual(0.5, drag.limits().radius.?.fail);
    try testing.expectEqual(3.0, steered.limitsAt(2).hole.?.fail);
    try testing.expectEqual(20.0, steered.limits().corner.?.pass);
    try testing.expect(builtin("Generic FDM, 0.4 mm nozzle").?.limits().hole == null);
    var bad = drag;
    bad.params.blade_cut.max_passes = 0;
    try testing.expect(!bad.valid());
}

test "a band judges: pass, marginal, fail" {
    const b: Band = .{ .pass = 0.42, .fail = 0.2 };
    try testing.expectEqual(Band.Verdict.pass, b.judge(0.42));
    try testing.expectEqual(Band.Verdict.marginal, b.judge(0.3));
    try testing.expectEqual(Band.Verdict.fail, b.judge(0.19));
    try testing.expect(!(Band{ .pass = 0.1, .fail = 0.2 }).valid());
}

test "a profile's overrides win over what its parameters give" {
    var p = builtin("Generic FDM, 0.4 mm nozzle").?;
    p.stroke = .{ .pass = 0.3, .fail = 0.15 };
    try testing.expectEqual(0.3, p.limits().stroke.pass);
    try testing.expectEqual(0.4, p.limits().gap.pass);
    p.params.fdm.slots = 0;
    try testing.expect(!p.valid());
}
