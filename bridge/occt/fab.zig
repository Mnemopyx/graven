//! Builds a part's fabrication slabs (graven_layout's fab.slabs) as solids
//! through OCCT: each slab's colour regions, exact 2D regions worked out
//! beforehand, swept straight up as faces, recorded as a topology-library
//! block (`layout.fab.program`) and run on its OCCT engine (direct
//! bindings). No 3D booleans: the colours cannot overlap.

const std = @import("std");
const occt = @import("zparades_occt");
const topo = @import("zparades");
const layout = @import("graven_layout");
const solid = occt.solid;
const Allocator = std.mem.Allocator;

pub const Error = Allocator.Error || error{Occt};

pub const Part = struct {
    colour: layout.model.FabColour,
    solid: solid.Shape,
    /// As OCCT measures it, and as the 2D areas and heights give it, mm³.
    volume: f64 = 0,
    expected: f64 = 0,
    valid: bool = false,
    /// Its operation's input hash in the block (`topo.Block.hashOf`): the
    /// same for the same solid, built or taken from a cache.
    hash: u64 = 0,
};

pub const Result = struct {
    parts: []Part,
    /// Faces OCCT would not sweep, rounds it would not make: skipped, each
    /// told as the block tells it.
    skipped: []const []const u8,
    /// How many of those are rounds: edges left square.
    unrounded: usize = 0,

    pub fn deinit(r: Result, gpa: Allocator) void {
        for (r.parts) |*p| p.solid.deinit();
        gpa.free(r.parts);
    }

    /// Adds every part to `doc`, named by its colour.
    pub fn addTo(r: Result, doc: *solid.doc.Doc, prefix: []const u8, a: Allocator) Error!void {
        for (r.parts) |*p| {
            const name = try std.fmt.allocPrintSentinel(a, "{s} ({s})", .{ prefix, p.colour.name }, 0);
            doc.addSolid(name, rgbOf(p.colour), &p.solid) catch |e| return noted(e);
        }
    }
};

/// A colour as OCCT takes it (sRGB, 0..1).
pub fn rgbOf(c: layout.model.FabColour) [3]f64 {
    return .{
        @as(f64, @floatFromInt(c.color.r)) / 255,
        @as(f64, @floatFromInt(c.color.g)) / 255,
        @as(f64, @floatFromInt(c.color.b)) / 255,
    };
}

threadlocal var last: []const u8 = "";

/// What the last OCCT failure here was, for messages.
pub fn lastError() []const u8 {
    return last;
}

pub fn noted(e: anyerror) Error {
    if (e == error.OutOfMemory) return error.OutOfMemory;
    last = solid.reason(e);
    if (last.len == 0) last = @errorName(e);
    return error.Occt;
}

/// Builds `body`: one solid (a compound of swept faces) per colour, as a
/// block (`layout.fab.program`) run on OCCT (`zparades_occt.Engine`). `a` holds
/// temporary geometry and the messages; the parts are allocated from `gpa`
/// (free with `Result.deinit`).
pub fn build(gpa: Allocator, a: Allocator, body: layout.fab.Body, opts: Options) Error!Result {
    return buildUntil(gpa, a, body, opts, null) catch |err| switch (err) {
        error.Canceled => unreachable,
        else => |e| return e,
    };
}

pub const Options = struct {
    trace: bool = false,
    check: bool = false,
    /// Solids kept from earlier builds by their operations' input hashes
    /// (`zparades_occt.ResultCache`, its allocator `gpa`): an operation
    /// whose inputs are unchanged takes its solid from there, not OCCT.
    cache: ?*occt.ResultCache = null,
};

/// As `build`, asking `stop` before each operation.
pub fn buildUntil(gpa: Allocator, a: Allocator, body: layout.fab.Body, opts: Options, stop: ?topo.Stop) (Error || error{Canceled})!Result {
    var clock = Clock.start();
    var eng: occt.Engine = .{ .gpa = gpa };
    var b: topo.Block = .init(gpa, .{ .solids = eng.solids(), .cache = if (opts.cache) |c| c.cache() else null, .stop = stop });
    defer b.deinit();
    const bp = try layout.fab.program(&b, a, body);
    b.end() catch |err| {
        if (err == error.Canceled) return error.Canceled;
        last = try std.fmt.allocPrint(a, "{f}", .{b.failure().?});
        return error.Occt;
    };
    const t_build = clock.lap();
    var skipped: std.ArrayList([]const u8) = .empty;
    var unrounded: usize = 0;
    for (b.skips()) |f| {
        try skipped.append(a, try std.fmt.allocPrint(a, "{f}", .{f}));
        if (f.kind == .round_at) unrounded += 1;
    }
    var parts: std.ArrayList(Part) = .empty;
    errdefer {
        for (parts.items) |*p| p.solid.deinit();
        parts.deinit(gpa);
    }
    for (bp) |p| {
        // The block's solid stays the block's; the part holds its own
        // reference to the same shape.
        const sh = occt.Engine.shape(b.get(p.solid));
        var v: f64 = p.expected;
        var ok = true;
        // OCCT's own measure and checker, on request (they take longer
        // than everything else); otherwise the volume is the 2D one.
        if (opts.check) {
            v = sh.volume() catch |e| return noted(e);
            ok = sh.valid() catch |e| return noted(e);
        }
        try parts.append(gpa, .{ .colour = p.colour, .solid = sh.clone(), .volume = v, .expected = p.expected, .valid = ok, .hash = b.hashOf(p.solid) });
    }
    if (opts.trace) std.debug.print("    {d} slabs, {d} operations built in {d:.0} ms, checked in {d:.0} ms\n", .{ body.slabs.len, b.program().len, t_build, clock.lap() });
    return .{ .parts = try parts.toOwnedSlice(gpa), .skipped = skipped.items, .unrounded = unrounded };
}

/// How finely rounded edges are meshed for 3MF beside the tolerance:
/// facets no more than this apart in direction (15°).
const round_angle = std.math.degreesToRadians(15.0);
/// Vertices this near (mm) are one: far under what a printer or a 3MF
/// file's six decimals tell apart, over what single precision loses.
const weld_within = 1e-4;

/// Rounds 3MF files' edges (`layout.produce.Rounder`) through OCCT. It
/// must outlive the rounder it gives.
pub const Rounding = struct {
    gpa: Allocator,
    stop: ?topo.Stop = null,

    pub fn rounder(r: *Rounding) layout.produce.Rounder {
        return .{ .ctx = r, .mesh = mesh };
    }

    fn mesh(ctx: *anyopaque, a: Allocator, body: layout.fab.Body, tolerance: f64) anyerror!?layout.threemf.Mesh {
        const r: *Rounding = @ptrCast(@alignCast(ctx));
        var built = buildUntil(r.gpa, a, body, .{}, r.stop) catch |err| switch (err) {
            error.Occt => return null,
            else => |e| return e,
        };
        defer built.deinit(r.gpa);
        // An edge it would not round, or a piece it left out.
        if (built.skipped.len > 0 or built.parts.len != 1) return null;
        const m = solid.mesh.mesh(r.gpa, &built.parts[0].solid, tolerance, round_angle) catch |e| {
            if (e == error.OutOfMemory) return error.OutOfMemory;
            return null;
        };
        defer m.deinit(r.gpa);
        const one = try layout.threemf.weld(a, m.xyz, m.idx, weld_within);
        // (A slicer needs it whole. It is not when, say, no edge lay at the
        // height to round: its layers are then still apart.)
        return if (try layout.threemf.closed(a, one)) one else null;
    }
};

/// Milliseconds between laps (monotonic).
pub const Clock = struct {
    last: i128,

    fn now() i128 {
        return @import("graven_platform").monotonicNs();
    }

    pub fn start() Clock {
        return .{ .last = now() };
    }

    pub fn lap(cl: *Clock) f64 {
        const t = now();
        defer cl.last = t;
        return @as(f64, @floatFromInt(t - cl.last)) / 1e6;
    }
};
