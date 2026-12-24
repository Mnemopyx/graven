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

/// Builds `slabs`: one solid (a compound of swept faces) per colour, as a
/// block (`layout.fab.program`) run on OCCT (`zparades_occt.Engine`). `a` holds
/// temporary geometry and the messages; the parts are allocated from `gpa`
/// (free with `Result.deinit`).
pub fn build(gpa: Allocator, a: Allocator, slabs: []const layout.fab.Slab, opts: Options) Error!Result {
    return buildUntil(gpa, a, slabs, opts, null) catch |err| switch (err) {
        error.Canceled => unreachable,
        else => |e| return e,
    };
}

pub const Options = struct {
    trace: bool = false,
    check: bool = false,
    /// Edges rounded once each colour's solid is made (`Fab.edges`); one
    /// that fails is left square and told in `skipped`.
    rounds: []const layout.fab.Round = &.{},
    /// Solids kept from earlier builds by their operations' input hashes
    /// (`zparades_occt.ResultCache`, its allocator `gpa`): an operation
    /// whose inputs are unchanged takes its solid from there, not OCCT.
    cache: ?*occt.ResultCache = null,
};

/// As `build`, asking `stop` before each operation.
pub fn buildUntil(gpa: Allocator, a: Allocator, slabs: []const layout.fab.Slab, opts: Options, stop: ?topo.Stop) (Error || error{Canceled})!Result {
    var clock = Clock.start();
    var eng: occt.Engine = .{ .gpa = gpa };
    var b: topo.Block = .init(gpa, .{ .solids = eng.solids(), .cache = if (opts.cache) |c| c.cache() else null, .stop = stop });
    defer b.deinit();
    const bp = try layout.fab.program(&b, a, slabs, opts.rounds);
    b.end() catch |err| {
        if (err == error.Canceled) return error.Canceled;
        last = try std.fmt.allocPrint(a, "{f}", .{b.failure().?});
        return error.Occt;
    };
    const t_build = clock.lap();
    var skipped: std.ArrayList([]const u8) = .empty;
    for (b.skips()) |f| try skipped.append(a, try std.fmt.allocPrint(a, "{f}", .{f}));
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
    if (opts.trace) std.debug.print("    {d} slabs, {d} operations built in {d:.0} ms, checked in {d:.0} ms\n", .{ slabs.len, b.program().len, t_build, clock.lap() });
    return .{ .parts = try parts.toOwnedSlice(gpa), .skipped = skipped.items };
}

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
