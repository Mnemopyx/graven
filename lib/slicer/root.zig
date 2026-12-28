//! Slicers run from here (Mnemopyx, 2026-12-28: "I use Bambu Studio. We'll
//! start with CLI integration for Bambu and Orca, then add Prusa"): the one
//! installed found, the user's own printer, process and filament profiles
//! read from it, and a plate of Graven's sliced with them by its command
//! line, its G-code to be read back.
//!
//! Nothing of the user's is written to: what a slicing needs is made in a
//! folder of its own. A slicer's command line takes only whole profiles,
//! where the files hold what differs from another. Where the slicer's own
//! are JSON (Bambu Studio, OrcaSlicer before 2.5), `presets.zig` puts them
//! together; OrcaSlicer 2.5 packs its own (`.opc`), and puts profiles in a
//! settings folder together itself: it is given a small one. PrusaSlicer's
//! are INI files, put together by `ini.zig`.
//!
//! No document and no GUI. What waits for the program is the caller's
//! (`command` gives what to run, `Outcome` reads what came of it).

const std = @import("std");
const platform = @import("graven_platform");
const Allocator = std.mem.Allocator;

pub const presets = @import("presets.zig");
pub const ini = @import("ini.zig");

/// A slicer's profiles, as its settings folder has them.
pub const Presets = union(enum) {
    json: presets.Presets,
    ini: ini.Presets,

    pub const Error = presets.Error;

    /// `f`'s, all of it in `a` (an arena).
    pub fn read(io: std.Io, a: Allocator, f: Found) Error!Presets {
        const name = f.slicer.folder();
        return if (f.slicer == .prusa) .{ .ini = try .read(io, a, f.data, name) } else .{ .json = try .read(io, a, f.data, name) };
    }

    pub fn printers(p: *Presets) Error![]const []const u8 {
        return switch (p.*) {
            inline else => |*x| x.printers(),
        };
    }

    pub fn processes(p: *Presets, printer: []const u8) Error![]const []const u8 {
        return switch (p.*) {
            inline else => |*x| x.processes(printer),
        };
    }

    /// The filaments for `printer`, and where a filament says which, for
    /// `process`.
    pub fn filaments(p: *Presets, printer: []const u8, process: []const u8) Error![]const []const u8 {
        return switch (p.*) {
            .json => |*x| x.filaments(printer),
            .ini => |*x| x.filaments(printer, process),
        };
    }

    /// `wanted` with what it leaves open filled in: the slicer's own
    /// selection, then the printer's defaults. What is still empty could not
    /// be told.
    pub fn choose(p: *Presets, wanted: Choice) Error!Choice {
        return switch (p.*) {
            inline else => |*x| x.choose(wanted),
        };
    }

    /// Whether `name` can be sliced with.
    pub fn may(p: *Presets, kind: presets.Kind, name: []const u8) bool {
        return switch (p.*) {
            inline else => |*x| x.may(kind, name),
        };
    }

    /// The bed of `printer`, its low and high corners, mm; null: not known.
    pub fn bed(p: *Presets, printer: []const u8) Error!?[2][2]f64 {
        return switch (p.*) {
            inline else => |*x| x.bed(printer),
        };
    }

    /// How many filaments `printer` prints with at once; null: as many as
    /// are asked for (a filament changer is not in its profile).
    pub fn slots(p: *Presets, printer: []const u8) ?usize {
        return switch (p.*) {
            .json => null,
            .ini => |*x| x.slots(printer),
        };
    }
};

/// The box round a bed's corners, "0x0", "250x210" …; null: not read.
pub fn bedOf(corners: []const []const u8) ?[2][2]f64 {
    if (corners.len == 0) return null;
    var b: [2][2]f64 = .{ @splat(std.math.inf(f64)), @splat(-std.math.inf(f64)) };
    for (corners) |x| {
        var it = std.mem.splitScalar(u8, x, 'x');
        for (0..2) |k| {
            const q = std.fmt.parseFloat(f64, std.mem.trim(u8, it.next() orelse return null, " ")) catch return null;
            b[0][k] = @min(b[0][k], q);
            b[1][k] = @max(b[1][k], q);
        }
    }
    return b;
}

pub const Slicer = enum(u8) {
    bambu,
    orca,
    prusa,

    pub fn label(s: Slicer) []const u8 {
        return switch (s) {
            .bambu => "Bambu Studio",
            .orca => "OrcaSlicer",
            .prusa => "PrusaSlicer",
        };
    }

    /// Its folder among settings, and the name of its `.conf` or `.ini`.
    pub fn folder(s: Slicer) []const u8 {
        return switch (s) {
            .bambu => "BambuStudio",
            .orca => "OrcaSlicer",
            .prusa => "PrusaSlicer",
        };
    }

    fn app(s: Slicer) platform.App {
        return switch (s) {
            .bambu => .{
                .commands = &.{ "bambu-studio", "BambuStudio" },
                .flatpak = "com.bambulab.BambuStudio",
                .appimages = &.{ "BambuStudio", "Bambu_Studio", "bambu-studio" },
                .windows = &.{"Bambu Studio\\bambu-studio.exe"},
                .macos = &.{"BambuStudio.app/Contents/MacOS/BambuStudio"},
            },
            .orca => .{
                .commands = &.{ "orca-slicer", "OrcaSlicer" },
                .flatpak = "com.orcaslicer.OrcaSlicer",
                .appimages = &.{ "OrcaSlicer", "Orca_Slicer", "orca-slicer" },
                .windows = &.{"OrcaSlicer\\orca-slicer.exe"},
                .macos = &.{"OrcaSlicer.app/Contents/MacOS/OrcaSlicer"},
            },
            .prusa => .{
                .commands = &.{ "prusa-slicer", "PrusaSlicer" },
                .flatpak = "com.prusa3d.PrusaSlicer",
                .appimages = &.{"PrusaSlicer"},
                // (The other one says nothing to who runs it.)
                .windows = &.{"Prusa3D\\PrusaSlicer\\prusa-slicer-console.exe"},
                .macos = &.{ "PrusaSlicer.app/Contents/MacOS/PrusaSlicer", "Original Prusa Drivers/PrusaSlicer.app/Contents/MacOS/PrusaSlicer" },
            },
        };
    }
};

/// The profiles to slice with, by the slicer's names for them; empty: the
/// one the slicer has selected, or the printer's own default.
pub const Choice = struct {
    printer: []const u8 = "",
    process: []const u8 = "",
    filament: []const u8 = "",
};

/// A slicer on this machine.
pub const Found = struct {
    slicer: Slicer,
    app: platform.FoundApp,
    /// Its settings' folder.
    data: []const u8,
};

/// `s` on this machine, or null; `chosen`: the program the user named.
pub fn find(io: std.Io, a: Allocator, s: Slicer, chosen: ?[]const u8) !?Found {
    const f = try platform.findApp(io, a, s.app(), chosen) orelse return null;
    return .{ .slicer = s, .app = f, .data = try std.fs.path.join(a, &.{ f.config, s.folder() }) };
}

/// A folder of its own to slice in, among what Graven can make again;
/// `clear` it after.
pub fn makeFolder(io: std.Io, a: Allocator) ![]const u8 {
    var some: [8]u8 = undefined;
    io.random(&some);
    const dir = try platform.appFile(a, .cache, try std.fmt.allocPrint(a, "slicing-{x}", .{&some}));
    try std.Io.Dir.cwd().createDirPath(io, dir);
    return dir;
}

/// Takes away `dir`, made by `makeFolder`, with all in it.
pub fn clear(io: std.Io, dir: []const u8) void {
    std.debug.assert(std.mem.startsWith(u8, std.fs.path.basename(dir), "slicing-"));
    std.Io.Dir.cwd().deleteTree(io, dir) catch {};
}

pub fn putPlate(io: std.Io, a: Allocator, dir: []const u8, bytes: []const u8) !void {
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ dir, plate_name }), .data = bytes });
}

/// The plate's name in the folder it is sliced in.
pub const plate_name = "plate.3mf";
/// The sliced file's: a 3MF that holds the G-code, as a printer takes it.
const sliced_name = "sliced.gcode.3mf";
/// PrusaSlicer's: the G-code.
const sliced_text = "sliced.gcode";

/// Writes what slicing with `choice` (none of it empty) needs into the
/// folder `dir` (absolute), and gives the command that slices the plate
/// there. A filament for each of `colours`, in order.
pub fn command(io: std.Io, a: Allocator, f: Found, all: *Presets, choice: Choice, colours: []const [3]u8, dir: []const u8) ![]const []const u8 {
    const p = switch (all.*) {
        .json => |*x| x,
        .ini => |*x| return commandIni(io, a, f, x, choice, colours, dir),
    };
    const cwd = std.Io.Dir.cwd();
    const out = try std.fs.path.join(a, &.{ dir, "out" });
    try cwd.createDirPath(io, out);
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(a, f.app.argv);
    // (Its sandbox sees the folder; the id stays last.)
    if (f.app.flatpak) try argv.insert(a, argv.items.len - 1, try std.fmt.allocPrint(a, "--filesystem={s}", .{dir}));

    // Where the profiles go: a settings folder of our own where the slicer
    // is to put them together, else anywhere.
    const own = try std.fs.path.join(a, &.{ dir, "settings" });
    if (p.packed_) {
        const from = try std.fs.path.join(a, &.{ f.data, "system" });
        const to = try std.fs.path.join(a, &.{ own, "system" });
        try cwd.createDirPath(io, to);
        var d = try cwd.openDir(io, from, .{ .iterate = true });
        defer d.close(io);
        var it = d.iterate();
        while (try it.next(io)) |e| if (std.mem.endsWith(u8, e.name, ".opc"))
            try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ to, e.name }), .data = try d.readFileAlloc(io, e.name, a, .limited(256 << 20)) });
        try argv.appendSlice(a, &.{ "--datadir", own });
    }
    const put = struct {
        fn put(i: std.Io, al: Allocator, root: []const u8, kind: presets.Kind, name: []const u8, v: std.json.Value) ![]const u8 {
            const folder = try std.fs.path.join(al, &.{ root, "user", "default", @tagName(kind) });
            try std.Io.Dir.cwd().createDirPath(i, folder);
            const path = try std.fs.path.join(al, &.{ folder, try std.fmt.allocPrint(al, "{s}.json", .{name}) });
            try std.Io.Dir.cwd().writeFile(i, .{ .sub_path = path, .data = try std.json.Stringify.valueAlloc(al, v, .{ .whitespace = .indent_1 }) });
            return path;
        }
    }.put;
    const machine = try put(io, a, own, .machine, "Graven printer", try p.whole(.machine, choice.printer, "Graven printer"));
    var process_ = try p.whole(.process, choice.process, "Graven process");
    // The plate on the bed, as the slicer has it: its temperature goes by it.
    if (p.plate) |x| try process_.object.put(a, "curr_bed_type", .{ .string = x });
    const process = try put(io, a, own, .process, "Graven process", process_);
    var filaments: std.ArrayList(u8) = .empty;
    for (colours, 1..) |c, n| {
        const name = try std.fmt.allocPrint(a, "Graven filament {d}", .{n});
        var v = try p.whole(.filament, choice.filament, name);
        // (Bambu Studio 2.9 refuses a second filament with no colour.)
        var list: std.json.Array = .init(a);
        try list.append(.{ .string = try std.fmt.allocPrint(a, "#{X:0>2}{X:0>2}{X:0>2}", .{ c[0], c[1], c[2] }) });
        try v.object.put(a, "filament_colour", .{ .array = list });
        try v.object.put(a, "default_filament_colour", .{ .array = list });
        if (n > 1) try filaments.append(a, ';');
        try filaments.appendSlice(a, try put(io, a, own, .filament, name, v));
    }
    try argv.appendSlice(a, &.{
        "--debug",                                      "1",
        // The parts stay where Graven stands them.
        "--arrange",                                    "0",
        "--load-settings",                              try std.fmt.allocPrint(a, "{s};{s}", .{ machine, process }),
        "--load-filaments",                             filaments.items,
        "--slice",                                      "0",
        "--outputdir",                                  out,
        "--export-3mf",                                 sliced_name,
        try std.fs.path.join(a, &.{ dir, plate_name }),
    });
    return argv.items;
}

fn commandIni(io: std.Io, a: Allocator, f: Found, p: *const ini.Presets, choice: Choice, colours: []const [3]u8, dir: []const u8) ![]const []const u8 {
    const cwd = std.Io.Dir.cwd();
    const out = try std.fs.path.join(a, &.{ dir, "out" });
    try cwd.createDirPath(io, out);
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(a, f.app.argv);
    if (f.app.flatpak) try argv.insert(a, argv.items.len - 1, try std.fmt.allocPrint(a, "--filesystem={s}", .{dir}));

    var all = try p.whole(choice);
    // As text, which we read; its printers take either.
    try all.put(a, "binary_gcode", "0");
    // (A colour for each of the printer's, the last again for the rest.)
    var list: std.ArrayList(u8) = .empty;
    if (colours.len > 0) for (0..p.slots(choice.printer)) |k| {
        const c = colours[@min(k, colours.len - 1)];
        try list.appendSlice(a, try std.fmt.allocPrint(a, "{s}#{X:0>2}{X:0>2}{X:0>2}", .{ if (k > 0) ";" else "", c[0], c[1], c[2] }));
    };
    for ([_][]const u8{ "filament_colour", "extruder_colour" }) |k| try all.put(a, k, list.items);
    for ([_][2][]const u8{ .{ "printer_settings_id", choice.printer }, .{ "print_settings_id", choice.process } }) |x| try all.put(a, x[0], x[1]);
    try all.put(a, "filament_settings_id", try std.fmt.allocPrint(a, "\"{s}\"", .{choice.filament}));
    var text: std.Io.Writer.Allocating = .init(a);
    for (all.keys(), all.values()) |k, v| try text.writer.print("{s} = {s}\n", .{ k, v });
    const settings = try std.fs.path.join(a, &.{ dir, "settings.ini" });
    try cwd.writeFile(io, .{ .sub_path = settings, .data = text.written() });
    // (Nothing read from the user's own folder, nor written there.)
    const own = try std.fs.path.join(a, &.{ dir, "settings" });
    try cwd.createDirPath(io, own);
    try argv.appendSlice(a, &.{
        "--datadir",                                    own,
        "--loglevel",                                   "1",
        "--load",                                       settings,
        // The parts stay where Graven stands them.
        "--dont-arrange",                               "--export-gcode",
        "--output",                                     try std.fs.path.join(a, &.{ out, sliced_text }),
        try std.fs.path.join(a, &.{ dir, plate_name }),
    });
    return argv.items;
}

/// What came of a slicing in the folder `dir`.
pub const Outcome = union(enum) {
    /// The sliced file's bytes.
    sliced: []const u8,
    /// Why there is none, in the slicer's words; empty: it did not say.
    failed: []const u8,
};

/// `said`: what the program printed.
pub fn outcome(io: std.Io, a: Allocator, dir: []const u8, ok: bool, said: []const u8) !Outcome {
    const cwd = std.Io.Dir.cwd();
    if (ok) for ([_][]const u8{ sliced_name, sliced_text }) |name| if (cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ dir, "out", name }), a, .limited(1 << 30))) |bytes| return .{ .sliced = bytes } else |err| switch (err) {
        error.OutOfMemory, error.Canceled => |e| return e,
        else => {},
    };
    const result = cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ dir, "out", "result.json" }), a, .limited(16 << 20)) catch "";
    // (Kept in `a`: `said` may be gone before it is read.)
    return .{ .failed = try a.dupe(u8, try reasonOf(a, result, said)) };
}

/// Why a slicing failed: what its `result.json` says, else the last line
/// it printed that says something.
fn reasonOf(a: Allocator, result: []const u8, said: []const u8) ![]const u8 {
    if (std.json.parseFromSliceLeaky(std.json.Value, a, result, .{})) |v| {
        if (presets.stringIn(v, "error_string")) |s| if (s.len > 0 and !std.mem.eql(u8, s, "Success.")) return s;
    } else |err| if (err == error.OutOfMemory) return error.OutOfMemory;
    var last: []const u8 = "";
    var lines = std.mem.tokenizeAny(u8, said, "\r\n");
    while (lines.next()) |raw| {
        var l = std.mem.trim(u8, raw, " \t");
        // (What every failure ends with, and what is said of having no
        // screen, say nothing.)
        if (l.len == 0 or std.mem.startsWith(u8, l, "run found error") or std.mem.indexOf(u8, l, "glfw") != null) continue;
        // A log line's time, thread, level and source.
        if (std.mem.lastIndexOf(u8, l, " run] ")) |k| l = l[k + " run] ".len ..];
        if (std.mem.lastIndexOf(u8, l, "[error]")) |k| l = std.mem.trimStart(u8, l[k + "[error]".len ..], " ");
        // (PrusaSlicer goes on to where in the G-code; the reason is here.)
        if (std.mem.indexOf(u8, l, " failed due to ")) |k| return std.mem.trimEnd(u8, l[k + " failed due to ".len ..], ":");
        last = l;
    }
    return last;
}

test "why a slicing failed" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const eql = std.testing.expectEqualStrings;
    try eql("Too tall.", try reasonOf(a, "{\"error_string\": \"Too tall.\", \"return_code\": -50}", "x"));
    try eql("process not compatible with printer.", try reasonOf(a, "",
        \\[2026-12-28 14:01:56.258289] [0x00007f9718700bc0] [error]   [BambuStudio.cpp:3451 run] process not compatible with printer.
        \\run found error, return -17, exit...
    ));
    try eql("invalid custom G-code sections", try reasonOf(a, "",
        \\90 => Exporting G-code to o.gcode
        \\G-code export to o.gcode failed due to invalid custom G-code sections:
        \\Parsing error at line 31: Not a variable name
    ));
    try eql("", try reasonOf(a, "", ""));
}

// With a slicer to try: GRAVEN_TRY_SLICER=bambu (orca, prusa), its program in
// GRAVEN_TRY_SLICER_PROGRAM when it is not installed, a 3MF in
// GRAVEN_TRY_SLICER_PLATE.
test "a plate sliced by the slicer here" {
    const which = std.meta.stringToEnum(Slicer, platform.env("GRAVEN_TRY_SLICER") orelse return error.SkipZigTest).?;
    const io = std.testing.io;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir = buf[0..try tmp.dir.realPath(io, &buf)];
    try tmp.dir.writeFile(io, .{ .sub_path = plate_name, .data = try std.Io.Dir.cwd().readFileAlloc(io, platform.env("GRAVEN_TRY_SLICER_PLATE").?, a, .limited(1 << 30)) });
    const f = (try find(io, a, which, platform.env("GRAVEN_TRY_SLICER_PROGRAM"))).?;
    var p: Presets = try .read(io, a, f);
    const c = try p.choose(.{});
    std.debug.print("{s}, {s}, {s}; {d} printers, {d} processes, {d} filaments\n", .{ c.printer, c.process, c.filament, (try p.printers()).len, (try p.processes(c.printer)).len, (try p.filaments(c.printer, c.process)).len });
    const argv = try command(io, a, f, &p, c, &.{ .{ 255, 0, 0 }, .{ 0, 0, 255 } }, dir);
    const r = try std.process.run(a, io, .{ .argv = argv });
    switch (try outcome(io, a, dir, r.term.success(), try std.mem.concat(a, u8, &.{ r.stdout, r.stderr }))) {
        .sliced => |bytes| if (platform.env("GRAVEN_TRY_SLICER_OUT")) |to| try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = to, .data = bytes }),
        .failed => |why| {
            std.debug.print("not sliced: {s}\n", .{why});
            return error.NotSliced;
        },
    }
}

test {
    _ = ini;
    _ = @import("condition.zig");
    _ = presets;
}
