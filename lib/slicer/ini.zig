//! The profiles a PrusaSlicer keeps in its settings folder:
//!
//!     PrusaSlicer.ini                      what is installed and selected
//!     vendor/<vendor>.ini                  its own, all of a vendor's in one
//!     {printer,print,filament}/<name>.ini  the user's, each whole
//!
//! A vendor's profile is a section, `[print:0.20mm @MK4]`, that holds what
//! differs from those it `inherits` (several, the later over the earlier;
//! names in stars are only inherited). Which printers a print or filament
//! profile is for is a condition on the printer's settings
//! (`condition.zig`).

const std = @import("std");
const Allocator = std.mem.Allocator;
const slicer = @import("root.zig");
const condition = @import("condition.zig");
const Error = @import("presets.zig").Error;
const Kind = @import("presets.zig").Kind;

/// Settings by name, as the files write them.
pub const Settings = std.array_hash_map.String([]const u8);
const Names = std.array_hash_map.String(void);

/// `Kind` as these files call it.
fn word(k: Kind) []const u8 {
    return switch (k) {
        .machine => "printer",
        .process => "print",
        .filament => "filament",
    };
}

/// A vendor's profiles, or the user's own.
const Source = struct {
    /// Empty: the user's own.
    vendor: []const u8,
    /// Filaments for any vendor's printers, called "… @Template" outside
    /// their file.
    templates: bool = false,
    profiles: std.EnumArray(Kind, std.array_hash_map.String(Settings)) = .initFill(.empty),
};

/// A profile, and whose it is.
const At = struct { source: *const Source, own: *const Settings };

pub const Presets = struct {
    a: Allocator,
    /// `PrusaSlicer.ini`, by section ("": what is before the first).
    conf: std.array_hash_map.String(Settings),
    /// The user's own first.
    sources: []const Source,

    /// Those in the settings folder `data`, all of it in `a` (an arena).
    pub fn read(io: std.Io, a: Allocator, data: []const u8, name: []const u8) Error!Presets {
        const text = std.Io.Dir.cwd().readFileAlloc(io, try std.fmt.allocPrint(a, "{s}/{s}.ini", .{ data, name }), a, .limited(16 << 20)) catch |err| return only(err) orelse error.NotSetUp;
        var p: Presets = .{ .a = a, .conf = .empty, .sources = &.{} };
        var it: Sections = .{ .text = text };
        while (it.next()) |s| try p.conf.put(a, s.name, try settingsOf(a, s.body));

        var sources: std.ArrayList(Source) = .empty;
        var mine: Source = .{ .vendor = "" };
        for (std.enums.values(Kind)) |k| {
            var each = try Files.open(io, a, data, word(k)) orelse continue;
            defer each.close();
            while (try each.next()) |f| try mine.profiles.getPtr(k).put(a, f.name, try settingsOf(a, f.text));
        }
        try sources.append(a, mine);
        if (try Files.open(io, a, data, "vendor")) |found| {
            var each = found;
            defer each.close();
            while (try each.next()) |f| {
                var s: Source = .{ .vendor = f.name };
                var in: Sections = .{ .text = f.text };
                while (in.next()) |x| if (std.mem.eql(u8, x.name, "vendor")) {
                    s.templates = std.mem.eql(u8, (try settingsOf(a, x.body)).get("templates_profile") orelse "", "1");
                } else for (std.enums.values(Kind)) |k| {
                    const w = word(k);
                    if (!std.mem.startsWith(u8, x.name, w) or x.name.len <= w.len or x.name[w.len] != ':') continue;
                    const n = x.name[w.len + 1 ..];
                    const as = if (s.templates and !isBase(n)) try std.fmt.allocPrint(a, "{s} @Template", .{n}) else n;
                    var own = try settingsOf(a, x.body);
                    if (s.templates) if (own.getPtr("inherits")) |up| {
                        var out: std.ArrayList(u8) = .empty;
                        var names: Strings = .{ .rest = up.* };
                        while (names.next()) |u| try out.appendSlice(a, try std.fmt.allocPrint(a, "{s}{s};", .{ u, if (isBase(u)) "" else " @Template" }));
                        up.* = out.items;
                    };
                    try s.profiles.getPtr(k).put(a, as, own);
                };
                try sources.append(a, s);
            }
        }
        p.sources = sources.items;
        return p;
    }

    /// Those that end the reading, of what may go wrong in it.
    fn only(err: anyerror) ?Error {
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.Canceled => error.Canceled,
            else => null,
        };
    }

    fn find(p: *const Presets, kind: Kind, name: []const u8) ?At {
        if (isBase(name)) return null;
        for (p.sources) |*s| if (s.profiles.getPtrConst(kind).getPtr(name)) |x| return .{ .source = s, .own = x };
        return null;
    }

    /// The setting `key` of `x`, its own or what it inherits. (The user's
    /// are whole: what they inherit says only where they come from.)
    fn setting(x: At, kind: Kind, key: []const u8, depth: usize) ?[]const u8 {
        if (x.own.get(key)) |v| return v;
        if (x.source.vendor.len == 0 or depth == deepest) return null;
        // (The later over the earlier.)
        var it = std.mem.splitBackwardsScalar(u8, x.own.get("inherits") orelse return null, ';');
        while (it.next()) |up| {
            const own = x.source.profiles.getPtrConst(kind).getPtr(std.mem.trim(u8, up, " \t")) orelse continue;
            if (setting(.{ .source = x.source, .own = own }, kind, key, depth + 1)) |v| return v;
        }
        return null;
    }

    /// A longer line of profiles than any has: one that inherits itself.
    const deepest = 32;

    fn of(p: *const Presets, kind: Kind, name: []const u8, key: []const u8) ?[]const u8 {
        return setting(p.find(kind, name) orelse return null, kind, key, 0);
    }

    /// Whose profile `name` is; for one of the user's, of the one it comes
    /// from.
    fn vendorOf(p: *const Presets, kind: Kind, name: []const u8) []const u8 {
        const x = p.find(kind, name) orelse return "";
        if (x.source.vendor.len > 0) return x.source.vendor;
        const up = p.find(kind, x.own.get("inherits") orelse return "") orelse return "";
        return up.source.vendor;
    }

    pub fn may(p: *const Presets, kind: Kind, name: []const u8) bool {
        return p.find(kind, name) != null;
    }

    /// Whether `name` is for the printer (and a filament, for the process
    /// too, when one is given).
    fn suits(p: *const Presets, kind: Kind, name: []const u8, printer: []const u8, process: []const u8) Error!bool {
        const x = p.find(kind, name) orelse return false;
        if (x.source.vendor.len > 0 and !x.source.templates and !std.mem.eql(u8, x.source.vendor, p.vendorOf(.machine, printer))) return false;
        if (!try p.allows(x, kind, .machine, printer, "compatible_printers", "compatible_printers_condition")) return false;
        return kind != .filament or process.len == 0 or try p.allows(x, kind, .process, process, "compatible_prints", "compatible_prints_condition");
    }

    /// Whether `x` takes `other`, by the names it lists, else by its
    /// condition, else any.
    fn allows(p: *const Presets, x: At, kind: Kind, other_kind: Kind, other: []const u8, list_key: []const u8, condition_key: []const u8) Error!bool {
        const o = p.find(other_kind, other) orelse return false;
        const list = setting(x, kind, list_key, 0) orelse "";
        if (list.len > 0) {
            const from = o.own.get("inherits") orelse "";
            var it: Strings = .{ .rest = list };
            while (it.next()) |n| if (std.mem.eql(u8, n, other) or o.source.vendor.len == 0 and std.mem.eql(u8, n, from)) return true;
            return false;
        }
        const text = setting(x, kind, condition_key, 0) orelse return true;
        if (text.len == 0) return true;
        const Look = struct {
            at: At,
            kind: Kind,
            pub fn get(l: @This(), key: []const u8) ?[]const u8 {
                return setting(l.at, l.kind, key, 0);
            }
        };
        return condition.holds(p.a, text, Look{ .at = o, .kind = other_kind }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // (One we cannot read: not offered.)
            error.Unread => return false,
        };
    }

    /// The printers the user has: those set up in the slicer, and their own.
    pub fn printers(p: *const Presets) Error![]const []const u8 {
        var out: Names = .empty;
        for (p.sources) |*s| for (s.profiles.getPtrConst(.machine).keys(), s.profiles.getPtrConst(.machine).values()) |n, *own| {
            if (isBase(n)) continue;
            const x: At = .{ .source = s, .own = own };
            if (std.mem.eql(u8, setting(x, .machine, "printer_technology", 0) orelse "FFF", "SLA")) continue;
            if (s.vendor.len > 0) {
                const set_up = p.conf.getPtr(try std.fmt.allocPrint(p.a, "vendor:{s}", .{s.vendor})) orelse continue;
                const model = setting(x, .machine, "printer_model", 0) orelse continue;
                const variant = setting(x, .machine, "printer_variant", 0) orelse continue;
                if (!listed(set_up.get(try std.fmt.allocPrint(p.a, "model:{s}", .{model})) orelse continue, variant)) continue;
            }
            try out.put(p.a, n, {});
        };
        return sorted(&out);
    }

    pub fn processes(p: *const Presets, printer: []const u8) Error![]const []const u8 {
        var out: Names = .empty;
        for (p.sources) |*s| for (s.profiles.getPtrConst(.process).keys()) |n|
            if (!isBase(n) and try p.suits(.process, n, printer, "")) try out.put(p.a, n, {});
        return sorted(&out);
    }

    /// The filaments for `printer` and `process`: those the user has.
    pub fn filaments(p: *const Presets, printer: []const u8, process: []const u8) Error![]const []const u8 {
        var out: Names = .empty;
        const had = p.conf.getPtr("filaments");
        for (p.sources) |*s| for (s.profiles.getPtrConst(.filament).keys()) |n| {
            if (isBase(n)) continue;
            if (s.vendor.len > 0) if (had) |h| if (!h.contains(n)) continue;
            if (try p.suits(.filament, n, printer, process)) try out.put(p.a, n, {});
        };
        return sorted(&out);
    }

    /// `wanted` with what it leaves open filled in: the slicer's own
    /// selection, then the printer's defaults. What is still empty could not
    /// be told.
    pub fn choose(p: *const Presets, wanted: slicer.Choice) Error!slicer.Choice {
        var c = wanted;
        const now: Settings = p.conf.get("presets") orelse .empty;
        if (c.printer.len == 0) if (now.get("printer")) |n| if (p.may(.machine, n)) {
            c.printer = n;
        };
        if (c.printer.len == 0) {
            const all = try p.printers();
            if (all.len > 0) c.printer = all[0];
        }
        if (c.printer.len == 0) return c;
        if (c.process.len == 0) c.process = try p.first(.process, c, now.get("print"), "default_print_profile");
        if (c.filament.len == 0) c.filament = try p.first(.filament, c, now.get("filament"), "default_filament_profile");
        return c;
    }

    fn first(p: *const Presets, kind: Kind, c: slicer.Choice, selected: ?[]const u8, default: []const u8) Error![]const u8 {
        if (selected) |n| if (try p.suits(kind, n, c.printer, c.process)) return n;
        var it: Strings = .{ .rest = p.of(.machine, c.printer, default) orelse "" };
        while (it.next()) |n| if (try p.suits(kind, n, c.printer, c.process)) return n;
        return "";
    }

    pub fn bed(p: *const Presets, printer: []const u8) Error!?[2][2]f64 {
        var corners: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, p.of(.machine, printer, "bed_shape") orelse return null, ',');
        while (it.next()) |x| try corners.append(p.a, x);
        return slicer.bedOf(corners.items);
    }

    /// How many filaments `printer` takes at once.
    pub fn slots(p: *const Presets, printer: []const u8) usize {
        return std.mem.count(u8, p.of(.machine, printer, "nozzle_diameter") orelse "", ",") + 1;
    }

    /// `c`'s three profiles whole, as the one file the command line takes.
    pub fn whole(p: *const Presets, c: slicer.Choice) Error!Settings {
        var out: Settings = .empty;
        inline for (.{ .{ Kind.process, c.process }, .{ Kind.filament, c.filament }, .{ Kind.machine, c.printer } }) |x|
            try p.flat(p.find(x[0], x[1]) orelse return error.NoProfile, x[0], &out, 0);
        // What only the files' own keeping is for; and the user's scripts,
        // which may do anything with the G-code.
        for ([_][]const u8{ "inherits", "alias", "renamed_from", "post_process", "compatible_printers", "compatible_printers_condition", "compatible_prints", "compatible_prints_condition" }) |k| _ = out.orderedRemove(k);
        return out;
    }

    fn flat(p: *const Presets, x: At, kind: Kind, out: *Settings, depth: usize) Error!void {
        if (x.source.vendor.len > 0 and depth < deepest) {
            var it = std.mem.splitScalar(u8, x.own.get("inherits") orelse "", ';');
            while (it.next()) |up| if (x.source.profiles.getPtrConst(kind).getPtr(std.mem.trim(u8, up, " \t"))) |own|
                try p.flat(.{ .source = x.source, .own = own }, kind, out, depth + 1);
        }
        for (x.own.keys(), x.own.values()) |k, v| try out.put(p.a, k, v);
    }
};

/// The `.ini` files of one folder.
const Files = struct {
    io: std.Io,
    a: Allocator,
    dir: std.Io.Dir,
    it: std.Io.Dir.Iterator,

    fn open(io: std.Io, a: Allocator, data: []const u8, sub: []const u8) Error!?Files {
        const d = std.Io.Dir.cwd().openDir(io, try std.fs.path.join(a, &.{ data, sub }), .{ .iterate = true }) catch |err| return Presets.only(err) orelse null;
        return .{ .io = io, .a = a, .dir = d, .it = d.iterate() };
    }

    fn close(f: *Files) void {
        f.dir.close(f.io);
    }

    fn next(f: *Files) Error!?struct { name: []const u8, text: []const u8 } {
        while (f.it.next(f.io) catch |err| return Presets.only(err) orelse null) |e| {
            if (!std.mem.endsWith(u8, e.name, ".ini")) continue;
            const text = f.dir.readFileAlloc(f.io, e.name, f.a, .limited(64 << 20)) catch |err| if (Presets.only(err)) |x| return x else continue;
            return .{ .name = try f.a.dupe(u8, e.name[0 .. e.name.len - ".ini".len]), .text = text };
        }
        return null;
    }
};

const Sections = struct {
    text: []const u8,
    begun: bool = false,

    fn next(s: *Sections) ?struct { name: []const u8, body: []const u8 } {
        var name: []const u8 = "";
        if (s.begun) {
            if (s.text.len == 0) return null;
            const end = std.mem.indexOfScalar(u8, s.text, '\n') orelse s.text.len;
            const line = std.mem.trim(u8, s.text[0..end], " \t\r");
            name = std.mem.trim(u8, line[1 .. std.mem.lastIndexOfScalar(u8, line, ']') orelse line.len], " \t");
            s.text = s.text[end..];
        }
        s.begun = true;
        const to = if (s.text.len > 0 and s.text[0] == '[') 0 else if (std.mem.indexOf(u8, s.text, "\n[")) |k| k + 1 else s.text.len;
        defer s.text = s.text[to..];
        return .{ .name = name, .body = s.text[0..to] };
    }
};

fn settingsOf(a: Allocator, text: []const u8) Allocator.Error!Settings {
    var out: Settings = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const l = std.mem.trim(u8, raw, " \t\r");
        if (l.len == 0 or l[0] == '#' or l[0] == ';') continue;
        const k = std.mem.indexOfScalar(u8, l, '=') orelse continue;
        try out.put(a, std.mem.trimEnd(u8, l[0..k], " \t"), std.mem.trimStart(u8, l[k + 1 ..], " \t"));
    }
    return out;
}

/// `"A";"B"`, or A;B. (No name has a quote or a semicolon in it.)
const Strings = struct {
    rest: []const u8,

    fn next(s: *Strings) ?[]const u8 {
        while (s.rest.len > 0) {
            const end = std.mem.indexOfScalar(u8, s.rest, ';') orelse s.rest.len;
            const x = std.mem.trim(u8, s.rest[0..end], " \t\"");
            s.rest = s.rest[@min(end + 1, s.rest.len)..];
            if (x.len > 0) return x;
        }
        return null;
    }
};

fn listed(list: []const u8, name: []const u8) bool {
    var it: Strings = .{ .rest = list };
    while (it.next()) |x| if (std.mem.eql(u8, x, name)) return true;
    return false;
}

/// Only inherited.
fn isBase(name: []const u8) bool {
    return name.len > 1 and name[0] == '*' and name[name.len - 1] == '*';
}

fn sorted(names: *Names) []const []const u8 {
    const all = names.keys();
    std.mem.sort([]const u8, all, {}, struct {
        fn less(_: void, x: []const u8, y: []const u8) bool {
            return std.ascii.lessThanIgnoreCase(x, y);
        }
    }.less);
    return all;
}

test "PrusaSlicer's profiles put together, and chosen for a printer" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "vendor", "printer", "print" }) |d| try tmp.dir.createDirPath(io, d);
    try tmp.dir.writeFile(io, .{ .sub_path = "S.ini", .data =
        \\# generated
        \\view_mode = simple
        \\
        \\[filaments]
        \\PLA @One = 1
        \\TPU @One = 1
        \\
        \\[presets]
        \\filament = PLA @One
        \\print = Gone
        \\printer = One 0.4
        \\
        \\[vendor:V]
        \\model:ONE = "0.4";"0.6"
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "vendor/V.ini", .data =
        \\[vendor]
        \\name = V
        \\[printer:*common*]
        \\bed_shape = 0x0,250x0,250x210,0x210
        \\nozzle_diameter = 0.4
        \\printer_notes = Leave.\nPRINTER_MODEL_ONE\n
        \\printer_model = ONE
        \\[printer:One 0.4]
        \\inherits = *common*
        \\printer_variant = 0.4
        \\default_print_profile = Fine @One
        \\[printer:Two 0.4]
        \\inherits = *common*
        \\printer_model = TWO
        \\printer_variant = 0.4
        \\printer_notes = PRINTER_MODEL_TWO
        \\nozzle_diameter = 0.4,0.4
        \\[print:*base*]
        \\perimeters = 2
        \\layer_height = 0.2
        \\[print:*thin*]
        \\layer_height = 0.1
        \\[print:Fine @One]
        \\inherits = *base*; *thin*
        \\compatible_printers_condition = printer_notes=~/.*MODEL_ONE.*/ and nozzle_diameter[0]==0.4
        \\start = G1 X1=2\nG1
        \\[print:Fine @Two]
        \\inherits = *base*
        \\compatible_printers_condition = printer_model=="TWO"
        \\[filament:PLA @One]
        \\compatible_printers_condition = printer_model=="ONE"
        \\[filament:TPU @One]
        \\compatible_prints_condition = layer_height > 0.15
        \\[filament:ABS @One]
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "printer/Mine.ini", .data = "inherits = Two 0.4\nprinter_model = TWO\nnozzle_diameter = 0.4,0.4,0.4\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "print/Thick.ini", .data = "inherits = Fine @One\nlayer_height = 0.3\npost_process = run me\ncompatible_printers = \"One 0.4\"\n" });
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];

    const p: Presets = try .read(io, a, root, "S");
    const S = struct {
        fn same(want: []const []const u8, got: []const []const u8) !void {
            try std.testing.expectEqual(want.len, got.len);
            for (want, got) |w, g| try std.testing.expectEqualStrings(w, g);
        }
    };
    // The one set up, and the user's own.
    try S.same(&.{ "Mine", "One 0.4" }, try p.printers());
    try S.same(&.{ "Fine @One", "Thick" }, try p.processes("One 0.4"));
    try S.same(&.{"Fine @Two"}, try p.processes("Mine"));
    try S.same(&.{"PLA @One"}, try p.filaments("One 0.4", "Fine @One"));
    try S.same(&.{ "PLA @One", "TPU @One" }, try p.filaments("One 0.4", "Thick"));
    try std.testing.expectEqual(3, p.slots("Mine"));
    try std.testing.expectEqual([2][2]f64{ .{ 0, 0 }, .{ 250, 210 } }, (try p.bed("One 0.4")).?);
    // The process selected went since: the printer's default.
    const c = try p.choose(.{});
    try S.same(&.{ "One 0.4", "Fine @One", "PLA @One" }, &.{ c.printer, c.process, c.filament });
    const w = try p.whole(c);
    try S.same(&.{ "2", "0.1", "G1 X1=2\\nG1", "0.4" }, &.{ w.get("perimeters").?, w.get("layer_height").?, w.get("start").?, w.get("nozzle_diameter").? });
    try std.testing.expect(!(try p.whole(.{ .printer = c.printer, .process = "Thick", .filament = c.filament })).contains("post_process"));
    try std.testing.expectError(error.NoProfile, p.whole(.{ .printer = c.printer, .process = "Gone", .filament = c.filament }));
    try std.testing.expectError(error.NotSetUp, Presets.read(io, a, root, "Other"));
}
