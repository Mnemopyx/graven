//! G-code: machine programs read for simulated manufacturing (Mnemopyx,
//! 2026-12-20; plan "G-code import and simulated manufacturing"). An FDM
//! printer's program (Marlin, Klipper, Bambu Lab's, and the slicers writing for them:
//! PrusaSlicer, OrcaSlicer, Bambu Studio, Cura) or a laser's (GRBL 1.1,
//! as LightBurn writes it) becomes the moves it makes: flat arrays, one
//! row a move, with what each move does (travels, extrudes, burns), its
//! feed, its tool, its layer and the line it came from.
//!
//! Every command is known to its dialect's table: one that moves the head
//! or changes how a move is made is followed; one with no effect on the
//! made geometry (fans, temperatures, messages, the firmware's checks) is
//! known and passed over. A command no table knows stops the reading
//! with the line it is on (Mnemopyx, 2026-12-15: unsupported input fails,
//! never a best-effort import). Graven never writes G-code yet.
//!
//! `plan.zig` times the moves as the firmware would plan them;
//! `measures.zig` is what there is to see of them (speeds, widths, layer
//! times).

const std = @import("std");
const core = @import("graven_core");
const zip = @import("graven_format_zip");
const Allocator = std.mem.Allocator;

pub const plan = @import("plan.zig");
pub const measures = @import("measures.zig");

pub const info: core.FormatInfo = .{
    .id = "gcode",
    .name = "G-code",
    .description = "Machine programs for FDM printers (Marlin, Klipper, Bambu Lab) and lasers (GRBL), read as moves to simulate; never written.",
    .extensions = &.{ ".gcode", ".gco", ".g", ".nc", ".gc" },
    .media_type = "text/x-gcode",
    .reads = true,
    .writes = false,
};

/// Whose commands a program is written in.
pub const Dialect = enum(u8) {
    marlin,
    klipper,
    grbl,
    /// Marlin's moves, and Bambu Lab's own commands for its printers.
    bambu,

    pub fn label(d: Dialect) []const u8 {
        return switch (d) {
            .marlin => "Marlin (and Prusa)",
            .klipper => "Klipper",
            .grbl => "GRBL (lasers)",
            .bambu => "Bambu Lab",
        };
    }

    /// Whether its machines lay down material (else they burn or cut it).
    pub fn additive(d: Dialect) bool {
        return d != .grbl;
    }
};

/// What a move does.
pub const Kind = enum(u8) {
    /// Moves with nothing made (G0, or no extrusion, or the laser off).
    travel,
    /// Lays down filament along it.
    extrude,
    /// Filament drawn back or pushed forward without moving (E only,
    /// G10/G11): zero length, takes time.
    retract,
    /// The laser on along it, at `amount` of full power.
    burn,
    /// A pause (G4): zero length, `amount` seconds.
    dwell,
};

/// What a slicer says a stretch of moves makes (`;TYPE:`, `;FEATURE:`).
pub const Feature = enum(u8) {
    none,
    outer_wall,
    inner_wall,
    infill,
    solid_infill,
    top,
    /// Gone over again with hardly any filament, to smooth a top surface.
    ironing,
    bottom,
    bridge,
    support,
    skirt,
    /// Laid beside what is made to get the nozzle ready: the printer's own
    /// start (Bambu Lab's purge line), a prime or wipe tower.
    purge,
    other,

    pub fn label(f: Feature) []const u8 {
        return switch (f) {
            .none => "Unmarked",
            .outer_wall => "Outer wall",
            .inner_wall => "Inner wall",
            .infill => "Sparse infill",
            .solid_infill => "Solid infill",
            .top => "Top surface",
            .ironing => "Ironing",
            .bottom => "Bottom surface",
            .bridge => "Bridge",
            .support => "Support",
            .skirt => "Skirt and brim",
            .purge => "Purge",
            .other => "Other",
        };
    }

    fn of(name_: []const u8) Feature {
        const n = std.mem.trim(u8, name_, " \t\r");
        const S = struct {
            fn has(h: []const u8, needle: []const u8) bool {
                if (needle.len > h.len) return false;
                for (0..h.len - needle.len + 1) |i| if (std.ascii.eqlIgnoreCase(h[i..][0..needle.len], needle)) return true;
                return false;
            }
        };
        if (S.has(n, "custom") or S.has(n, "tower")) return .purge;
        if (S.has(n, "support")) return .support;
        if (S.has(n, "skirt") or S.has(n, "brim")) return .skirt;
        if (S.has(n, "bridge")) return .bridge;
        if (S.has(n, "outer") or S.has(n, "external perimeter") or std.mem.eql(u8, n, "WALL-OUTER")) return .outer_wall;
        if (S.has(n, "inner") or S.has(n, "perimeter") or std.mem.eql(u8, n, "WALL-INNER")) return .inner_wall;
        if (S.has(n, "ironing")) return .ironing;
        if (S.has(n, "top")) return .top;
        if (S.has(n, "bottom")) return .bottom;
        if (S.has(n, "solid")) return .solid_infill;
        if (S.has(n, "infill") or std.mem.eql(u8, n, "FILL")) return .infill;
        if (n.len == 0) return .none;
        return .other;
    }
};

/// A program's moves. Move `i` goes from `pos[i]` to `pos[i + 1]`
/// (mm, the machine's axes, z up).
pub const Program = struct {
    dialect: Dialect,
    /// `moves + 1` points.
    pos: []const [3]f32,
    kind: []const Kind,
    /// mm/s asked for (F).
    feed: []const f32,
    /// extrude: filament, mm (negative drawn back); burn: power, 0 to 1;
    /// dwell: seconds; else 0.
    amount: []const f32,
    /// The bead's width, mm (extrude only; from `;WIDTH:` or worked out).
    width: []const f32,
    /// The acceleration the firmware had at it, mm/s².
    accel: []const f32,
    tool: []const u8,
    feature: []const Feature,
    /// Index into `layers` (extrude; others take the layer they are in).
    layer: []const u32,
    /// 1-based source line.
    line: []const u32,
    /// Each layer's z, mm, in order made.
    layers: []const f32,
    /// What the slicer reckoned the whole takes, seconds, when it says.
    slicer_seconds: ?f64 = null,
    /// The bed it was made for, when it says.
    bed: ?Bed = null,
    /// Where its first tool lays from where the moves say, mm: the slicer
    /// took this off them (`extruder_offset`; Bambu Lab's printers: 0, 2).
    nozzle: [2]f32 = .{ 0, 0 },
    /// Which slicer or program wrote it, when it says.
    producer: []const u8 = "",
    /// The square corner velocity / junction deviation the firmware
    /// takes the corners at (from the file, else the dialect's default).
    corner: plan.Corner,
    /// How many lines the source has.
    lines: u32,
    /// The tools (filament slots) used, as a bit set.
    tools_used: u32 = 0,

    pub fn count(p: Program) usize {
        return p.kind.len;
    }

    /// The bounds of the moves that make something (extrude but for a purge,
    /// burn), else of all; `.{min, max}`.
    pub fn bounds(p: Program) [2][3]f32 {
        var lo: [3]f32 = @splat(std.math.inf(f32));
        var hi: [3]f32 = @splat(-std.math.inf(f32));
        var any = false;
        for (p.kind, 0..) |k, i| {
            if (k != .extrude and k != .burn or p.feature[i] == .purge) continue;
            any = true;
            for (0..3) |c| {
                lo[c] = @min(lo[c], p.pos[i][c], p.pos[i + 1][c]);
                hi[c] = @max(hi[c], p.pos[i][c], p.pos[i + 1][c]);
            }
        }
        if (!any) for (p.pos) |q| for (0..3) |c| {
            lo[c] = @min(lo[c], q[c]);
            hi[c] = @max(hi[c], q[c]);
        };
        if (p.pos.len == 0) return .{ @splat(0), @splat(0) };
        return .{ lo, hi };
    }

    /// The first move on source line `line` (or after it), or null.
    pub fn moveAtLine(p: Program, line: u32) ?usize {
        var lo: usize = 0;
        var hi: usize = p.line.len;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            if (p.line[mid] < line) lo = mid + 1 else hi = mid;
        }
        return if (lo < p.line.len) lo else null;
    }
};

/// A machine's bed in its program's coordinates: its low and high corners
/// and how high it makes things (0: not said), mm.
pub const Bed = struct { lo: [2]f32, hi: [2]f32, high: f32 = 0 };

/// Why a program could not be read: the line and the command there.
pub const Diag = struct {
    line: u32 = 0,
    command: [24]u8 = @splat(0),
    command_len: u8 = 0,
    why: Why = .unknown_command,

    pub const Why = enum { unknown_command, bad_number, no_moves, bad_container };

    pub fn commandText(d: *const Diag) []const u8 {
        return d.command[0..d.command_len];
    }

    fn set(d: *Diag, line: u32, cmd: []const u8, why: Why) void {
        d.line = line;
        d.why = why;
        const n = @min(cmd.len, d.command.len);
        @memcpy(d.command[0..n], cmd[0..n]);
        d.command_len = @intCast(n);
    }

    /// One sentence saying what was wrong, into `buf`.
    pub fn message(d: *const Diag, buf: []u8) []const u8 {
        return switch (d.why) {
            .unknown_command => std.fmt.bufPrint(buf, "Line {d}: {s} is not a command Graven knows for this dialect, so the program was not read.", .{ d.line, d.commandText() }),
            .bad_number => std.fmt.bufPrint(buf, "Line {d}: {s} has a value that is not a number.", .{ d.line, d.commandText() }),
            .no_moves => std.fmt.bufPrint(buf, "The program makes no moves.", .{}),
            .bad_container => std.fmt.bufPrint(buf, "The 3MF holds no G-code plate (Metadata/plate_1.gcode).", .{}),
        } catch buf[0..0];
    }
};

pub const Error = Allocator.Error || error{ Unsupported, Canceled };

/// Asked now and then by long work, whether to stop.
pub const Stop = struct {
    ctx: *anyopaque,
    asked: *const fn (ctx: *anyopaque) bool,

    /// On pass `i` of a loop: asks once in some thousands.
    pub fn check(stop: ?Stop, i: usize) error{Canceled}!void {
        if (i & 0x3fff != 0) return;
        if (stop) |s| if (s.asked(s.ctx)) return error.Canceled;
    }
};

/// The G-code in `bytes`: the file itself, or a Bambu `.gcode.3mf`
/// (a 3MF zip whose plates are G-code), its first plate.
pub fn source(a: Allocator, bytes: []const u8, diag: *Diag) Error![]const u8 {
    if (!zip.isZip(bytes)) return bytes;
    var it = zip.Entries.init(bytes) orelse {
        diag.set(0, "", .bad_container);
        return error.Unsupported;
    };
    while (it.next()) |e| {
        if (std.mem.startsWith(u8, e.name, "Metadata/plate_") and std.mem.endsWith(u8, e.name, ".gcode"))
            return zip.read(a, e) catch {
                diag.set(0, "", .bad_container);
                return error.Unsupported;
            };
    }
    diag.set(0, "", .bad_container);
    return error.Unsupported;
}

/// The dialect `text` is most likely written in: what its slicer or
/// firmware markers say, else GRBL for laser programs (M3/M4 and no E),
/// else Marlin.
pub fn detect(text: []const u8) Dialect {
    const has = struct {
        fn f(h: []const u8, n: []const u8) bool {
            return std.mem.indexOf(u8, h, n) != null;
        }
    }.f;
    if (has(text, "gcode_flavor = klipper") or has(text, ";FLAVOR:Klipper") or has(text, "SET_VELOCITY_LIMIT") or has(text, "EXCLUDE_OBJECT_DEFINE")) return .klipper;
    if (has(text, "M1002 gcode_claim_action") or has(text, "printer_model = Bambu Lab")) return .bambu;
    if (has(text, "LightBurn") or has(text, "GRBL") or has(text, "Grbl")) return .grbl;
    // A laser program turns a spindle (laser) on and never extrudes.
    var lasers = false;
    var extrudes = false;
    var lines = std.mem.splitScalar(u8, text[0..@min(text.len, 1 << 20)], '\n');
    while (lines.next()) |raw| {
        const l = stripComment(raw);
        if (l.len == 0) continue;
        if (startsWord(l, "M3") or startsWord(l, "M4") or startsWord(l, "M03") or startsWord(l, "M04")) lasers = true;
        if ((startsWord(l, "G1") or startsWord(l, "G01")) and std.mem.indexOfScalar(u8, l, 'E') != null) extrudes = true;
    }
    if (lasers and !extrudes) return .grbl;
    return .marlin;
}

fn startsWord(l: []const u8, w: []const u8) bool {
    if (!std.ascii.startsWithIgnoreCase(l, w)) return false;
    return l.len == w.len or !std.ascii.isDigit(l[w.len]) and l[w.len] != '.';
}

fn stripComment(raw: []const u8) []const u8 {
    var l = raw;
    if (std.mem.indexOfScalar(u8, l, ';')) |k| l = l[0..k];
    // GRBL's and LinuxCNC's comments in brackets.
    if (std.mem.indexOfScalar(u8, l, '(')) |k| l = l[0..k];
    return std.mem.trim(u8, l, " \t\r");
}

/// The options a program is read with.
pub const Options = struct {
    dialect: ?Dialect = null,
    /// Filament diameter, mm, unless the file says.
    filament: f32 = 1.75,
    /// Largest arc chord error, mm (G2/G3 drawn as straight pieces).
    arc_tolerance: f32 = 0.01,
    /// The S value meaning full laser power (GRBL's $30).
    laser_max: f32 = 1000,
    /// Ends the reading with `error.Canceled`.
    stop: ?Stop = null,
};

/// Reads `text` (G-code) into its moves, allocated from `a`.
pub fn read(a: Allocator, text: []const u8, options: Options, diag: *Diag) Error!Program {
    var r: Reader = .{ .a = a, .opt = options, .dialect = options.dialect orelse detect(text), .diag = diag };
    r.corner = plan.Corner.defaultFor(r.dialect);
    r.accel = plan.defaultAccel(r.dialect);
    try r.pos.append(a, .{ 0, 0, 0 });
    r.scanSettings(text);
    var lines = std.mem.splitScalar(u8, text, '\n');
    var n: u32 = 0;
    while (lines.next()) |raw| {
        n += 1;
        try Stop.check(options.stop, n);
        try r.lineOf(raw, n);
    }
    if (r.kind.items.len == 0) {
        diag.set(0, "", .no_moves);
        return error.Unsupported;
    }
    return .{
        .dialect = r.dialect,
        .pos = r.pos.items,
        .kind = r.kind.items,
        .feed = r.feed_.items,
        .amount = r.amount.items,
        .width = r.width_.items,
        .accel = r.accel_.items,
        .tool = r.tool_.items,
        .feature = r.feature_.items,
        .layer = r.layer_.items,
        .line = r.line_.items,
        .layers = r.layers.items,
        .slicer_seconds = r.slicer_seconds,
        .bed = r.bed,
        .nozzle = r.nozzle,
        .producer = r.producer,
        .corner = r.corner,
        .lines = n,
        .tools_used = r.tools_used,
    };
}

const Reader = struct {
    a: Allocator,
    opt: Options,
    dialect: Dialect,
    diag: *Diag,
    pos: std.ArrayList([3]f32) = .empty,
    kind: std.ArrayList(Kind) = .empty,
    feed_: std.ArrayList(f32) = .empty,
    amount: std.ArrayList(f32) = .empty,
    width_: std.ArrayList(f32) = .empty,
    accel_: std.ArrayList(f32) = .empty,
    tool_: std.ArrayList(u8) = .empty,
    feature_: std.ArrayList(Feature) = .empty,
    layer_: std.ArrayList(u32) = .empty,
    line_: std.ArrayList(u32) = .empty,
    layers: std.ArrayList(f32) = .empty,
    /// Something but a purge was laid in the last layer.
    layer_made: bool = false,
    /// Between `;FLUSH_START` and `;FLUSH_END`.
    flushing: bool = false,

    // The machine's state.
    at: [3]f64 = .{ 0, 0, 0 },
    e: f64 = 0,
    /// G92 offsets are folded into `at`/`e` as the firmware does: the
    /// position is the machine's.
    offset: [3]f64 = .{ 0, 0, 0 },
    e_offset: f64 = 0,
    absolute: bool = true,
    e_absolute: bool = true,
    inches: bool = false,
    feed: f64 = 25,
    accel: f64 = 1000,
    tool: u8 = 0,
    tools_used: u32 = 0,
    feature: Feature = .none,
    width: ?f32 = null,
    height: ?f32 = null,
    /// GRBL: M3 (constant) or M4 (dynamic) on, and S.
    laser_on: bool = false,
    power: f64 = 0,
    retracted: f64 = 0,
    firmware_retract: f64 = 0.8,
    corner: plan.Corner = .{ .junction_deviation = 0.013 },
    slicer_seconds: ?f64 = null,
    bed: ?Bed = null,
    nozzle: [2]f32 = .{ 0, 0 },
    producer: []const u8 = "",

    /// Settings stated anywhere in the file (slicers write theirs at the
    /// end): filament diameter, time estimates, the producer.
    fn scanSettings(r: *Reader, text: []const u8) void {
        var lines = std.mem.splitScalar(u8, text, '\n');
        var k: usize = 0;
        while (lines.next()) |raw| : (k += 1) {
            const t = std.mem.trim(u8, raw, " \t\r");
            if (t.len == 0 or t[0] != ';') continue;
            const c = std.mem.trim(u8, t[1..], " \t");
            if (valueAfter(c, "filament_diameter =")) |v| r.opt.filament = parseFirst(v) orelse r.opt.filament;
            if (valueAfter(c, "TIME:")) |v| r.slicer_seconds = std.fmt.parseFloat(f64, v) catch r.slicer_seconds;
            if (valueAfter(c, "estimated printing time (normal mode) =")) |v| r.slicer_seconds = durationOf(v) orelse r.slicer_seconds;
            if (std.mem.indexOf(u8, c, "total estimated time:")) |at| r.slicer_seconds = durationOf(c[at + "total estimated time:".len ..]) orelse r.slicer_seconds;
            if (valueAfter(c, "extruder_offset =")) |v| if (cornerOf(v[0 .. std.mem.indexOfScalar(u8, v, ',') orelse v.len])) |q| {
                r.nozzle = q;
            };
            for ([_][]const u8{ "bed_shape =", "printable_area =" }) |k_| if (valueAfter(c, k_)) |v| if (bedOf(v)) |b| {
                r.bed = .{ .lo = b.lo, .hi = b.hi, .high = if (r.bed) |was| was.high else 0 };
            };
            for ([_][]const u8{ "max_print_height =", "printable_height =" }) |k_| if (valueAfter(c, k_)) |v| if (parseFirst(v)) |h| if (r.bed) |*b| {
                b.high = @floatCast(h);
            };
            if (r.producer.len == 0) {
                if (valueAfter(c, "generated by ")) |v| r.producer = v;
                if (valueAfter(c, "Generated with ")) |v| r.producer = v;
                if (valueAfter(c, "BambuStudio ")) |_| r.producer = "Bambu Studio";
                if (valueAfter(c, "LightBurn ")) |_| r.producer = c;
                if (std.mem.startsWith(u8, c, "FLAVOR:")) r.producer = "Cura";
            }
        }
    }

    fn fail(r: *Reader, line: u32, cmd: []const u8, why: Diag.Why) error{Unsupported} {
        r.diag.set(line, cmd, why);
        return error.Unsupported;
    }

    fn lineOf(r: *Reader, raw: []const u8, n: u32) Error!void {
        const t = std.mem.trim(u8, raw, " \t\r");
        if (t.len == 0) return;
        if (t[0] == ';') return r.comment(std.mem.trim(u8, t[1..], " \t"));
        // A line number (N) and checksum (*) aside.
        var l = stripComment(t);
        if (l.len > 0 and (l[0] == 'N' or l[0] == 'n')) {
            var k: usize = 1;
            while (k < l.len and std.ascii.isDigit(l[k])) k += 1;
            l = std.mem.trimStart(u8, l[k..], " \t");
        }
        if (std.mem.indexOfScalar(u8, l, '*')) |k| l = std.mem.trimEnd(u8, l[0..k], " \t");
        if (l.len == 0) return;
        if (r.dialect == .bambu and bambuOnly(l)) return;
        // GRBL's system commands ($H, $X, $J=…) and status queries.
        if (l[0] == '$' or l[0] == '?' or l[0] == '~' or l[0] == '!') {
            if (r.dialect == .grbl) return;
            return r.fail(n, l[0..@min(l.len, 8)], .unknown_command);
        }
        // Klipper's extended commands: a word, then NAME=value.
        if (std.ascii.isAlphabetic(l[0]) and l.len > 1 and (std.ascii.isAlphabetic(l[1]) or l[1] == '_') or l[0] == '_')
            return r.extended(l, n);
        // A line may hold several words; the command is the first G, M
        // or T word, then its parameters. GRBL also allows parameter-only
        // lines (a modal G1 continuing).
        try r.command(l, n);
    }

    /// Whether `l` is one of Bambu Lab's own commands, none of which lays
    /// anything: what its printers report, check and calibrate, its filament
    /// changer's steps (`T255` and the like among them), wiping. They come
    /// with words that are not numbers ("M620 S0A"), so they are known by
    /// their first alone. The commands are those of the start, end and
    /// change G-code in Bambu Studio 2.9's own profiles, and `M1031`, which
    /// it puts round what it irons.
    fn bambuOnly(l: []const u8) bool {
        if (std.mem.startsWith(u8, l, "SYNC ")) return true;
        var k: usize = 1;
        while (k < l.len and std.ascii.isDigit(l[k])) k += 1;
        const code = std.fmt.parseInt(u32, l[1..k], 10) catch return false;
        const variant = k < l.len and l[k] == '.';
        const ms = [_]u32{
            142,  145,  211,  290,  480, 481, 562,  620,  621,  622,  623,  624,  625,  628,  629,  630,  639,  640,  641,
            650,  651,  710,  900,  901, 960, 963,  964,  969,  970,  971,  972,  973,  974,  975,  976,  977,  980,  981,
            982,  983,  984,  985,  991, 993, 1001, 1002, 1003, 1004, 1006, 1007, 1009, 1010, 1012, 1015, 1026, 1028, 1030,
            1031, 1040, 9711, 9714, 9833,
        };
        const gs = [_]u32{ 29, 34, 37, 39, 130, 150, 151, 380, 381, 383, 387, 389, 390, 392, 2814, 3811 };
        return switch (l[0]) {
            // (M73.2, M201.2 and M204.2 set what M73, M201 and M204 do not.)
            'M' => variant and (code == 73 or code == 201 or code == 204) or std.mem.indexOfScalar(u32, &ms, code) != null,
            'G' => variant and code == 28 or std.mem.indexOfScalar(u32, &gs, code) != null,
            // The filaments that are not one: none, the external spool.
            'T' => code > 31,
            else => false,
        };
    }

    /// What is being laid.
    fn laying(r: *const Reader) Feature {
        return if (r.flushing) .purge else r.feature;
    }

    fn comment(r: *Reader, c: []const u8) void {
        if (valueAfter(c, "TYPE:")) |v| r.feature = .of(v);
        if (valueAfter(c, "FEATURE:")) |v| r.feature = .of(v);
        // A change of filament or tool, whatever was being laid.
        if (valueAfter(c, "FLUSH_START") != null) r.flushing = true;
        if (valueAfter(c, "FLUSH_END") != null) r.flushing = false;
        if (valueAfter(c, "WIDTH:")) |v| r.width = std.fmt.parseFloat(f32, v) catch null;
        if (valueAfter(c, "HEIGHT:")) |v| r.height = std.fmt.parseFloat(f32, v) catch null;
        // Orca and Bambu write `; LINE_WIDTH: 0.45` and `; LAYER_HEIGHT: 0.2`.
        if (valueAfter(c, "LINE_WIDTH:")) |v| r.width = std.fmt.parseFloat(f32, v) catch null;
        if (valueAfter(c, "LAYER_HEIGHT:")) |v| r.height = std.fmt.parseFloat(f32, v) catch null;
    }

    fn extended(r: *Reader, l: []const u8, n: u32) Error!void {
        var it = std.mem.tokenizeAny(u8, l, " \t");
        const word = it.next().?;
        const S = struct {
            fn eqAny(w: []const u8, names: []const []const u8) bool {
                for (names) |x| if (std.ascii.eqlIgnoreCase(w, x)) return true;
                return false;
            }
        };
        if (r.dialect != .klipper) return r.fail(n, word, .unknown_command);
        if (std.ascii.eqlIgnoreCase(word, "SET_VELOCITY_LIMIT")) {
            while (it.next()) |p| {
                if (paramEq(p, "ACCEL")) |v| r.accel = v;
                if (paramEq(p, "SQUARE_CORNER_VELOCITY")) |v| r.corner = .{ .square_corner_velocity = @floatCast(v) };
            }
            return;
        }
        if (std.ascii.eqlIgnoreCase(word, "SET_RETRACTION")) {
            while (it.next()) |p| if (paramEq(p, "RETRACT_LENGTH")) |v| {
                r.firmware_retract = v;
            };
            return;
        }
        // Known with no effect on the made geometry: object exclusion,
        // pressure advance, the bed mesh, input shaping, timelapse, and the
        // start and end macros (a printer's own; what they do before and
        // after the print makes nothing).
        const known = [_][]const u8{
            "EXCLUDE_OBJECT_DEFINE", "EXCLUDE_OBJECT_START",   "EXCLUDE_OBJECT_END", "EXCLUDE_OBJECT",
            "SET_PRESSURE_ADVANCE",  "BED_MESH_CALIBRATE",     "BED_MESH_PROFILE",   "BED_MESH_CLEAR",
            "SET_INPUT_SHAPER",      "TIMELAPSE_TAKE_FRAME",   "TIMELAPSE_RENDER",   "PRINT_START",
            "START_PRINT",           "PRINT_END",              "END_PRINT",          "SET_PRINT_STATS_INFO",
            "SET_FAN_SPEED",         "SET_HEATER_TEMPERATURE", "TEMPERATURE_WAIT",   "SET_GCODE_VARIABLE",
            "SET_LED",               "RESPOND",                "SAVE_GCODE_STATE",   "RESTORE_GCODE_STATE",
            "_ON_LAYER_CHANGE",      "SET_IDLE_TIMEOUT",       "CLEAN_NOZZLE",       "PURGE_LINE",
            "LINE_PURGE",            "SMART_PARK",             "KAMP_LINE_PURGE",    "SET_SKEW",
            "SKEW_PROFILE",          "Z_TILT_ADJUST",          "QUAD_GANTRY_LEVEL",  "M486",
        };
        if (S.eqAny(word, &known)) return;
        return r.fail(n, word, .unknown_command);
    }

    fn command(r: *Reader, l: []const u8, n: u32) Error!void {
        // Words: letter + number.
        var words: [24]struct { letter: u8, value: f64, text: []const u8 } = undefined;
        var count: usize = 0;
        var k: usize = 0;
        while (k < l.len) {
            while (k < l.len and (l[k] == ' ' or l[k] == '\t')) k += 1;
            if (k >= l.len) break;
            const letter = std.ascii.toUpper(l[k]);
            if (!std.ascii.isAlphabetic(letter)) return r.fail(n, l[k..@min(l.len, k + 8)], .bad_number);
            k += 1;
            const s = k;
            while (k < l.len and l[k] != ' ' and l[k] != '\t' and !std.ascii.isAlphabetic(l[k])) k += 1;
            const text = l[s..k];
            // Some carry words, not numbers, and lay nothing: messages, files,
            // the firmware and printer a file is for (M115, M862), the
            // name of what is printed (M486).
            const value = std.fmt.parseFloat(f64, text) catch blk: {
                if (count > 0 and words[0].letter == 'M') for ([_]f64{ 23, 28, 30, 32, 115, 117, 118, 486, 862, 1002, 1003 }) |m| if (@floor(words[0].value) == m) return;
                // (A flag alone; Prusa's G29 has one called G.)
                if (text.len == 0 and (letter != 'G' and letter != 'M' or count > 0 and words[0].value == 29)) break :blk 0;
                return r.fail(n, l[s - 1 .. @min(l.len, k)], .bad_number);
            };
            if (count == words.len) return r.fail(n, l[0..@min(l.len, 8)], .bad_number);
            words[count] = .{ .letter = letter, .value = value, .text = l[s - 1 .. k] };
            count += 1;
        }
        if (count == 0) return;
        const ws = words[0..count];
        const get = struct {
            fn f(w: @TypeOf(ws), c: u8) ?f64 {
                for (w[1..]) |x| if (x.letter == c) return x.value;
                return null;
            }
        }.f;
        const first = ws[0];
        switch (first.letter) {
            'G' => {
                const g = first.value;
                const gi: i32 = @intFromFloat(@round(g * 10));
                switch (gi) {
                    0, 10 => try r.move(ws, n, gi == 0, null),
                    20, 30 => try r.move(ws, n, false, gi == 20),
                    40 => {
                        // G4 P ms or S s.
                        const secs = (get(ws, 'S') orelse 0) + (get(ws, 'P') orelse 0) / 1000;
                        try r.push(.dwell, n, @floatCast(secs), 0);
                    },
                    100 => {
                        if (r.dialect == .grbl) return; // GRBL: G10 L2/L20 sets coordinate systems.
                        try r.push(.retract, n, @floatCast(-r.firmware_retract), 0);
                    },
                    110 => try r.push(.retract, n, @floatCast(r.firmware_retract), 0),
                    170, 180, 190, 940, 610, 640, 400, 490, 800, 530, 540, 550, 560, 570, 580, 590, 431, 930 => {}, // planes, feed modes, path control, offsets cancelled
                    200 => r.inches = true,
                    210 => r.inches = false,
                    280 => {
                        // Home: the named axes (all when none) go to 0.
                        var any = false;
                        for ("XYZ", 0..) |c, i| if (get(ws, c) != null) {
                            any = true;
                            r.at[i] = 0;
                            r.offset[i] = 0;
                        };
                        if (!any) {
                            r.at = .{ 0, 0, 0 };
                            r.offset = .{ 0, 0, 0 };
                        }
                        try r.jump();
                    },
                    290, 291, 292, 293, 294, 295, 296 => {}, // bed levelling (Marlin G29, Prusa's), probing
                    300, 301, 340, 380, 381, 382, 383, 384, 420 => {},
                    310, 320, 330, 350 => {}, // probes, delta calibration, tramming
                    600 => {},
                    120, 270, 4270, 7500 => {}, // Prusa's: nozzle wiped, parked, tools calibrated
                    900 => r.absolute = true,
                    910 => r.absolute = false,
                    920 => {
                        // Set position: the machine stays; what it calls here changes.
                        var any = false;
                        for ("XYZ", 0..) |c, i| if (get(ws, c)) |v| {
                            any = true;
                            r.offset[i] = r.at[i] - r.units(v);
                        };
                        if (get(ws, 'E')) |v| {
                            any = true;
                            r.e_offset = r.e - v;
                        }
                        if (!any) {
                            r.offset = r.at;
                            r.e_offset = r.e;
                        }
                    },
                    else => return r.fail(n, first.text, .unknown_command),
                }
            },
            'M' => try r.mcode(ws, n, first.value, first.text),
            'T' => {
                // T0…Tn: the tool (filament slot) for what follows.
                const t: u8 = @intFromFloat(@min(31, @max(0, first.value)));
                r.tool = t;
                r.tools_used |= @as(u32, 1) << @intCast(t);
            },
            // Prusa's: the tool parked.
            'P' => if (r.dialect != .marlin) return r.fail(n, first.text, .unknown_command),
            'X', 'Y', 'Z', 'F', 'S', 'E', 'I', 'J' => {
                // A parameter-only line: GRBL continues its modal motion;
                // a lone F or S sets them.
                if (get(ws, 'F') == null and first.letter == 'F') r.feed = r.units(first.value) / 60;
                if (first.letter == 'S' and count == 1) {
                    r.power = first.value;
                    return;
                }
                if (r.dialect != .grbl) return r.fail(n, first.text, .unknown_command);
                var shifted: [25]@TypeOf(words[0]) = undefined;
                shifted[0] = .{ .letter = 'G', .value = 1, .text = "G1" };
                @memcpy(shifted[1 .. count + 1], ws);
                try r.move(shifted[0 .. count + 1], n, false, null);
            },
            else => return r.fail(n, first.text, .unknown_command),
        }
    }

    fn mcode(r: *Reader, ws: anytype, n: u32, m: f64, text: []const u8) Error!void {
        const get = struct {
            fn f(w: @TypeOf(ws), c: u8) ?f64 {
                for (w[1..]) |x| if (x.letter == c) return x.value;
                return null;
            }
        }.f;
        const mi: i32 = @intFromFloat(@round(m * 10));
        switch (mi) {
            820 => r.e_absolute = true,
            830 => r.e_absolute = false,
            30, 40 => {
                // Laser on: constant (M3) or dynamic (M4) power; Marlin's
                // spindle and laser too.
                r.laser_on = true;
                if (get(ws, 'S')) |s| r.power = s;
            },
            50 => r.laser_on = false,
            2040 => {
                // Marlin: P printing, T travel, S both (mm/s²).
                if (get(ws, 'P') orelse get(ws, 'S')) |v| r.accel = v;
            },
            2050 => {
                if (get(ws, 'J')) |v| r.corner = .{ .junction_deviation = @floatCast(v) };
            },
            2010, 2020, 2030, 2060, 2070, 2080, 2090 => {}, // max accelerations, feeds, retract settings: the planner's own limits
            else => {
                // Known with no effect on the made geometry.
                const known = [_]i32{
                    0,    10,   20,   300,  60,    70,    80,    90,    170,  180,  730,  840,  1040, 1050,
                    1060, 1070, 1090, 1100, 1140,  1150,  1170,  1180,  1190, 1200, 1210, 1260, 1270, 1400,
                    1410, 1490, 1500, 1550, 1630,  1640,  1900,  1910,  2000, 2100, 2110, 2120, 2180, 2200,
                    2210, 2300, 2400, 2500, 2800,  2900,  3000,  3010,  3020, 3030, 3040, 3500, 3510, 3550,
                    3800, 4000, 4050, 4060, 4070,  4100,  4120,  4130,  4200, 4210, 4280, 4860, 5000, 5010,
                    5020, 5030, 5040, 5400, 5550,  5690,  5720,  5730,  5750, 5930, 6000, 6010, 6020, 6030,
                    6040, 6200, 6210, 6220, 6230,  6240,  6250,  6300,  6400, 6500, 6510, 7010, 8500, 8510,
                    8600, 8610, 8620, 8621, 8622,  8623,  8624,  8625,  8626, 8627, 8628, 8629, 8700, 8710,
                    8760, 8770, 8780, 8900, 9000,  9010,  9060,  9070,  9120, 9130, 9140, 9150, 9160, 9170,
                    9190, 9280, 9500, 9600, 9690,  9700,  9710,  9720,  9730, 9740, 9750, 9760, 9810, 9820,
                    9830, 9910, 9970, 9980, 10020, 10030, 10060, 10070, 1000, 1080, 1130, 1160, 3600, 4500,
                    4510, 9820, 9220, 9230, 6800,  2010,  9810,  1920,  1550, 1490, 5100,
                    // Prusa's: what is loaded, watched and calibrated.
                    770,  1420, 2170, 4030, 5730,  5740,  5910,  7020,  7080,
                };
                for (known) |k| if (k == mi) return;
                // Prusa's M862.x checks.
                if (mi >= 8620 and mi <= 8629) return;
                return r.fail(n, text, .unknown_command);
            },
        }
    }

    fn units(r: *const Reader, v: f64) f64 {
        return if (r.inches) v * 25.4 else v;
    }

    /// G0/G1 (`arc` null) or G2/G3 (`arc`: clockwise).
    fn move(r: *Reader, ws: anytype, n: u32, rapid: bool, arc: ?bool) Error!void {
        const get = struct {
            fn f(w: @TypeOf(ws), c: u8) ?f64 {
                for (w[1..]) |x| if (x.letter == c) return x.value;
                return null;
            }
        }.f;
        if (get(ws, 'F')) |f| r.feed = r.units(f) / 60;
        if (get(ws, 'S')) |s| r.power = s;
        var to = r.at;
        for ("XYZ", 0..) |c, i| if (get(ws, c)) |v| {
            to[i] = if (r.absolute) r.units(v) + r.offset[i] else r.at[i] + r.units(v);
        };
        var de: f64 = 0;
        if (get(ws, 'E')) |v| {
            const e_to = if (r.e_absolute) v + r.e_offset else r.e + v;
            de = e_to - r.e;
            r.e = e_to;
        }
        const moves_xy = to[0] != r.at[0] or to[1] != r.at[1];
        const moves_any = moves_xy or to[2] != r.at[2];
        if (!moves_any) {
            if (de != 0) try r.push(.retract, n, @floatCast(de), 0);
            return;
        }
        if (arc) |cw| {
            // Centre from I, J (relative to the start), or radius R.
            const x0 = r.at[0];
            const y0 = r.at[1];
            var cx: f64 = undefined;
            var cy: f64 = undefined;
            if (get(ws, 'I') != null or get(ws, 'J') != null) {
                cx = x0 + r.units(get(ws, 'I') orelse 0);
                cy = y0 + r.units(get(ws, 'J') orelse 0);
            } else if (get(ws, 'R')) |rr_| {
                const rr = r.units(rr_);
                const dx = to[0] - x0;
                const dy = to[1] - y0;
                const d = @sqrt(dx * dx + dy * dy);
                if (d == 0 or @abs(rr) < d / 2) return r.fail(n, "G2/G3 R", .bad_number);
                const h = @sqrt(rr * rr - d * d / 4);
                // The centre to the right of the chord for a clockwise arc
                // of R > 0 (the short way).
                var side: f64 = if (cw) -1 else 1;
                if (rr < 0) side = -side;
                cx = x0 + dx / 2 - side * h * dy / d;
                cy = y0 + dy / 2 + side * h * dx / d;
            } else return r.fail(n, "G2/G3", .bad_number);
            const rad = @sqrt((x0 - cx) * (x0 - cx) + (y0 - cy) * (y0 - cy));
            const a0 = std.math.atan2(y0 - cy, x0 - cx);
            var a1 = std.math.atan2(to[1] - cy, to[0] - cx);
            if (cw) {
                if (a1 >= a0) a1 -= 2 * std.math.pi;
            } else {
                if (a1 <= a0) a1 += 2 * std.math.pi;
            }
            if (!moves_xy) a1 = a0 + @as(f64, if (cw) -2 * std.math.pi else 2 * std.math.pi);
            const sweep = a1 - a0;
            const tol: f64 = r.opt.arc_tolerance;
            const step = if (rad > tol) 2 * std.math.acos(1 - tol / rad) else @as(f64, std.math.pi / 4.0);
            const pieces: usize = @max(1, @min(720, @as(usize, @intFromFloat(@ceil(@abs(sweep) / @max(step, 1e-3))))));
            const from = r.at;
            const e_each = de / @as(f64, @floatFromInt(pieces));
            for (1..pieces + 1) |k| {
                const f = @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(pieces));
                const ang = a0 + sweep * f;
                const p: [3]f64 = if (k == pieces) to else .{ cx + rad * @cos(ang), cy + rad * @sin(ang), from[2] + (to[2] - from[2]) * f };
                try r.segment(p, e_each, n, rapid);
            }
            return;
        }
        try r.segment(to, de, n, rapid);
    }

    fn segment(r: *Reader, to: [3]f64, de: f64, n: u32, rapid: bool) Error!void {
        const dx = to[0] - r.at[0];
        const dy = to[1] - r.at[1];
        const dz = to[2] - r.at[2];
        const len = @sqrt(dx * dx + dy * dy + dz * dz);
        var kind: Kind = .travel;
        var amount: f32 = 0;
        var width: f32 = 0;
        if (r.dialect == .grbl) {
            if (!rapid and r.laser_on and r.power > 0) {
                kind = .burn;
                amount = @floatCast(@min(1, r.power / r.opt.laser_max));
            }
        } else if (de > 0 and (dx != 0 or dy != 0)) {
            kind = .extrude;
            amount = @floatCast(de);
            const layer_z: f32 = @floatCast(to[2]);
            if (r.layers.items.len == 0 or @abs(r.layers.items[r.layers.items.len - 1] - layer_z) > 1e-4) {
                // A new layer at each new z extruded at (z hops travel).
                // One purged in alone, above what is laid next, was none: a
                // Prusa cleans its nozzle in the air, before the first
                // layer and at each change of tool.
                const L = r.layers.items;
                if (L.len > 0 and !r.layer_made and layer_z < L[L.len - 1]) {
                    if (L.len > 1 and @abs(L[L.len - 2] - layer_z) <= 1e-4) {
                        // Back in the layer it left.
                        _ = r.layers.pop();
                        var k = r.layer_.items.len;
                        while (k > 0 and r.layer_.items[k - 1] == L.len - 1) : (k -= 1) r.layer_.items[k - 1] -= 1;
                    } else L[L.len - 1] = layer_z;
                } else try r.layers.append(r.a, layer_z);
                r.layer_made = false;
            }
            if (r.laying() != .purge) r.layer_made = true;
            const h: f32 = r.height orelse blk: {
                const L = r.layers.items;
                break :blk if (L.len >= 2) @max(0.05, L[L.len - 1] - L[L.len - 2]) else @max(0.05, layer_z);
            };
            width = r.width orelse blk: {
                // Filament volume over the path, as a rectangle with
                // rounded sides (the slicers' model): w = A/h + h(1 - π/4).
                const fa = std.math.pi * r.opt.filament * r.opt.filament / 4;
                const area: f32 = @floatCast(de * fa / @max(len, 1e-6));
                break :blk @max(0.05, area / h + h * (1 - std.math.pi / 4.0));
            };
            r.tools_used |= @as(u32, 1) << @intCast(r.tool);
        } else if (de != 0 and dx == 0 and dy == 0) {
            kind = .retract;
            amount = @floatCast(de);
        }
        r.at = to;
        try r.pos.append(r.a, .{ @floatCast(to[0]), @floatCast(to[1]), @floatCast(to[2]) });
        try r.kind.append(r.a, kind);
        try r.feed_.append(r.a, @floatCast(r.feed));
        try r.amount.append(r.a, amount);
        try r.width_.append(r.a, width);
        try r.accel_.append(r.a, @floatCast(r.accel));
        try r.tool_.append(r.a, r.tool);
        try r.feature_.append(r.a, r.laying());
        try r.layer_.append(r.a, @intCast(@max(1, r.layers.items.len) - 1));
        try r.line_.append(r.a, n);
    }

    /// A move of no length that takes time (retract, dwell).
    fn push(r: *Reader, kind: Kind, n: u32, amount: f32, _: f32) Error!void {
        const p = r.pos.items[r.pos.items.len - 1];
        try r.pos.append(r.a, p);
        try r.kind.append(r.a, kind);
        try r.feed_.append(r.a, @floatCast(r.feed));
        try r.amount.append(r.a, amount);
        try r.width_.append(r.a, 0);
        try r.accel_.append(r.a, @floatCast(r.accel));
        try r.tool_.append(r.a, r.tool);
        try r.feature_.append(r.a, r.laying());
        try r.layer_.append(r.a, @intCast(@max(1, r.layers.items.len) - 1));
        try r.line_.append(r.a, n);
    }

    /// The head moved without a move (homing): a travel there.
    fn jump(r: *Reader) Error!void {
        const p = r.pos.items[r.pos.items.len - 1];
        const to: [3]f32 = .{ @floatCast(r.at[0]), @floatCast(r.at[1]), @floatCast(r.at[2]) };
        if (std.mem.eql(f32, &p, &to)) return;
        try r.pos.append(r.a, to);
        try r.kind.append(r.a, .travel);
        try r.feed_.append(r.a, @floatCast(r.feed));
        try r.amount.append(r.a, 0);
        try r.width_.append(r.a, 0);
        try r.accel_.append(r.a, @floatCast(r.accel));
        try r.tool_.append(r.a, r.tool);
        try r.feature_.append(r.a, r.laying());
        try r.layer_.append(r.a, @intCast(@max(1, r.layers.items.len) - 1));
        try r.line_.append(r.a, if (r.line_.items.len > 0) r.line_.items[r.line_.items.len - 1] else 0);
    }
};

fn valueAfter(c: []const u8, key: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, c, key)) return null;
    return std.mem.trim(u8, c[key.len..], " \t");
}

fn paramEq(p: []const u8, name: []const u8) ?f64 {
    const eq = std.mem.indexOfScalar(u8, p, '=') orelse return null;
    if (!std.ascii.eqlIgnoreCase(p[0..eq], name)) return null;
    return std.fmt.parseFloat(f64, p[eq + 1 ..]) catch null;
}

fn parseFirst(v: []const u8) ?f32 {
    var it = std.mem.tokenizeAny(u8, v, ", ;");
    return std.fmt.parseFloat(f32, it.next() orelse return null) catch null;
}

/// "1d 2h 3m 4s" (any of them) in seconds.
fn durationOf(v: []const u8) ?f64 {
    var total: f64 = 0;
    var any = false;
    var k: usize = 0;
    const s = std.mem.trim(u8, v, " \t");
    while (k < s.len) {
        while (k < s.len and !std.ascii.isDigit(s[k])) {
            if (s[k] == ';') return if (any) total else null;
            k += 1;
        }
        const b = k;
        while (k < s.len and (std.ascii.isDigit(s[k]) or s[k] == '.')) k += 1;
        if (b == k) break;
        const x = std.fmt.parseFloat(f64, s[b..k]) catch return null;
        const unit: u8 = if (k < s.len) s[k] else 's';
        total += x * @as(f64, switch (unit) {
            'd' => 86400,
            'h' => 3600,
            'm' => 60,
            else => 1,
        });
        any = true;
        k += 1;
    }
    return if (any) total else null;
}

test "an FDM program: layers, extrusion, retracts, features, arcs, the slicer's time" {
    const text =
        \\; generated by PrusaSlicer 2.8.1
        \\M82
        \\G28
        \\G92 E0
        \\;LAYER_CHANGE
        \\;Z:0.2
        \\G1 Z0.2 F600
        \\;TYPE:External perimeter
        \\;WIDTH:0.45
        \\G1 X10 Y0 E0.5 F1800
        \\G1 X10 Y10 E1.0
        \\G1 E0.2 F2400 ; retract
        \\G1 X0 Y10 F9000
        \\G1 E1.0
        \\;TYPE:Internal infill
        \\G2 X0 Y0 I0 J-5 E1.5
        \\M106 S255
        \\;LAYER_CHANGE
        \\G1 Z0.4
        \\G1 X5 Y5 E2.0
        \\; estimated printing time (normal mode) = 1m 30s
    ;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diag: Diag = .{};
    const p = try read(arena.allocator(), text, .{}, &diag);
    try std.testing.expectEqual(Dialect.marlin, p.dialect);
    try std.testing.expectEqual(@as(usize, 2), p.layers.len);
    try std.testing.expectApproxEqAbs(@as(f32, 0.4), p.layers[1], 1e-6);
    try std.testing.expectEqual(@as(?f64, 90), p.slicer_seconds);
    var extrudes: usize = 0;
    var retracts: usize = 0;
    var infill: usize = 0;
    for (p.kind, p.feature) |k, f| {
        if (k == .extrude) extrudes += 1;
        if (k == .retract) retracts += 1;
        if (k == .extrude and f == .infill) infill += 1;
    }
    try std.testing.expectEqual(@as(usize, 2), retracts);
    try std.testing.expect(infill > 4); // the arc, in pieces
    try std.testing.expectEqual(infill + 2, extrudes);
    // The arc ends where it was asked to, on the circle round (0, 5).
    const last_arc = p.pos[p.pos.len - 3];
    try std.testing.expectApproxEqAbs(@as(f32, 0), last_arc[0], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0), last_arc[1], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.45), p.width[1], 1e-6);
}

test "an unknown command stops the reading at its line" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diag: Diag = .{};
    try std.testing.expectError(error.Unsupported, read(arena.allocator(), "G1 X1 E1\nG1 X2 E2\nM9999\n", .{}, &diag));
    try std.testing.expectEqual(@as(u32, 3), diag.line);
    try std.testing.expectEqualStrings("M9999", diag.commandText());
}

test "a GRBL laser program: burns at power, rapids travel, inches" {
    const text =
        \\; LightBurn 1.7
        \\G00 G17 G40 G21 G54
        \\G90
        \\M4
        \\G0 X10 Y10
        \\G1 X20 S500 F3000
        \\Y20
        \\M5
        \\G20
        \\G0 X1
    ;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diag: Diag = .{};
    const p = try read(arena.allocator(), text, .{}, &diag);
    try std.testing.expectEqual(Dialect.grbl, p.dialect);
    try std.testing.expectEqual(Kind.burn, p.kind[1]);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), p.amount[1], 1e-6);
    try std.testing.expectEqual(Kind.burn, p.kind[2]);
    try std.testing.expectApproxEqAbs(@as(f32, 20), p.pos[3][1], 1e-6);
    try std.testing.expectEqual(Kind.travel, p.kind[3]);
    try std.testing.expectApproxEqAbs(@as(f32, 25.4), p.pos[4][0], 1e-4);
}

test "Klipper: extended commands known, velocity limits followed" {
    const text =
        \\;FLAVOR:Klipper
        \\PRINT_START BED=60 EXTRUDER=210
        \\SET_VELOCITY_LIMIT ACCEL=5000 SQUARE_CORNER_VELOCITY=8
        \\G1 Z0.2
        \\G1 X10 E1 F3000
        \\G10
        \\G11
        \\PRINT_END
    ;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diag: Diag = .{};
    const p = try read(arena.allocator(), text, .{}, &diag);
    try std.testing.expectEqual(Dialect.klipper, p.dialect);
    try std.testing.expectEqual(@as(f32, 5000), p.accel[1]);
    try std.testing.expectEqual(plan.Corner{ .square_corner_velocity = 8 }, p.corner);
    try std.testing.expectEqual(Kind.retract, p.kind[2]);
    try std.testing.expect(p.amount[2] < 0 and p.amount[3] > 0);
    var d2: Diag = .{};
    try std.testing.expectError(error.Unsupported, read(arena.allocator(), ";FLAVOR:Klipper\nMY_OWN_MACRO\n", .{}, &d2));
    try std.testing.expectEqualStrings("MY_OWN_MACRO", d2.commandText());
}

/// A bed's box from its outline, "0x0,220x0,220x220,0x220".
/// "128x2.5": 128, 2.5.
fn cornerOf(text: []const u8) ?[2]f32 {
    const t = std.mem.trim(u8, text, " ");
    const cut = std.mem.indexOfScalar(u8, t, 'x') orelse return null;
    return .{ std.fmt.parseFloat(f32, t[0..cut]) catch return null, std.fmt.parseFloat(f32, t[cut + 1 ..]) catch return null };
}

fn bedOf(text: []const u8) ?Bed {
    var b: Bed = .{ .lo = @splat(std.math.inf(f32)), .hi = @splat(-std.math.inf(f32)) };
    var it = std.mem.splitScalar(u8, text, ',');
    while (it.next()) |corner| {
        const q = cornerOf(corner) orelse return null;
        for (0..2) |k| {
            b.lo[k] = @min(b.lo[k], q[k]);
            b.hi[k] = @max(b.hi[k], q[k]);
        }
    }
    return if (b.hi[0] > b.lo[0] and b.hi[1] > b.lo[1]) b else null;
}

test "Bambu Lab's own commands are passed over, its moves followed" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const text =
        \\; BambuStudio 02.09.02.65
        \\M73.2 R1.0
        \\M1002 gcode_claim_action : 2
        \\G29.1 Z0
        \\M620 S0A
        \\T0
        \\G150.3
        \\T1000
        \\M621 S0A
        \\M622 J1
        \\G380 S2 Z30 F300
        \\M623
        \\; extruder_offset = 0x2,1x3
        \\M83
        \\; FEATURE: Custom
        \\G1 X10 Y10 Z0.2 F6000
        \\G1 X20 E1
        \\; FEATURE: Outer wall
        \\M620 S255
        \\T255
        \\M621 S255
        \\M1031 S1 ;IRONING_EXTRUSIONS_START
        \\; FEATURE: Ironing
        \\G1 X30 E1
    ;
    var d: Diag = .{};
    try std.testing.expectEqual(Dialect.bambu, detect(text));
    const p = try read(arena.allocator(), text, .{}, &d);
    try std.testing.expectEqual(3, p.count());
    try std.testing.expectEqual([2]f32{ 0, 2 }, p.nozzle);
    // (The purge is no part of what is made.)
    try std.testing.expectEqual(@as(f32, 20), p.bounds()[0][0]);
    try std.testing.expectEqual(1, p.tools_used);
    try std.testing.expectEqual(.ironing, p.feature[p.count() - 1]);
    try std.testing.expectEqual(@as(f32, 0.2), p.pos[3][2]);
    try std.testing.expectError(error.Unsupported, read(arena.allocator(), "M83\nM1999\n", .{ .dialect = .bambu }, &d));
    // Another maker's printer knows none of them.
    try std.testing.expectError(error.Unsupported, read(arena.allocator(), text, .{ .dialect = .marlin }, &d));
}

test "a slicer's bed" {
    const b = bedOf("-110x-110,110x-110,110x110,-110x110").?;
    try std.testing.expectEqual([2]f32{ -110, -110 }, b.lo);
    try std.testing.expectEqual([2]f32{ 110, 110 }, b.hi);
    try std.testing.expectEqual(null, bedOf("round"));
}

test "durations" {
    try std.testing.expectEqual(@as(?f64, 3723), durationOf("1h 2m 3s"));
    try std.testing.expectEqual(@as(?f64, 90061), durationOf("1d 1h 1m 1s"));
}

test {
    _ = plan;
}

test "Prusa's checks carry words, and lay nothing" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const text =
        \\; generated by PrusaSlicer 2.9.8
        \\M862.3 P "COREONEINDX" ; printer model check
        \\M862.6 P"Input shaper" ; FW feature check
        \\M115 U7.0.1+16905
        \\T0 S1 L2 D0
        \\G427 R2 P3
        \\G29 G ; absorb heat
        \\;TYPE:Custom
        \\G0 X5 Z1
        \\G1 X6 E1 ; the nozzle cleaned in the air
        \\M574 S0 V35 T225 F6.76977
        \\M486 S0
        \\M486 APlate, left
        \\M83
        \\;TYPE:Perimeter
        \\G1 X10 Y10 Z0.2 F6000
        \\G1 X20 E1
        \\G1 X5 Z1.2
        \\;FLUSH_START
        \\G1 X6 E1
        \\;FLUSH_END
        \\G1 X10 Y12 Z0.2
        \\G1 X20 E1
        \\G1 Z0.4
        \\G1 X10 E1
        \\P0 S1
    ;
    var d: Diag = .{};
    const p = try read(arena.allocator(), text, .{ .dialect = .marlin }, &d);
    try std.testing.expectEqualSlices(f32, &.{ 0.2, 0.4 }, p.layers);
    try std.testing.expectEqualSlices(u32, &.{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 }, p.layer);
}
