//! The profiles a Bambu Studio or OrcaSlicer keeps in its settings folder:
//!
//!     system/<vendor>.json, system/<vendor>/{machine,process,filament}/…
//!     system/<vendor>.opc                  (OrcaSlicer 2.5: packed)
//!     user/<account>/{machine,process,filament}/…
//!     <slicer>.conf                        what is installed and selected
//!
//! Each file holds what differs from the profile it `inherits`, some with
//! what others `include`. They are read as they are asked for: a vendor has
//! thousands.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Value = std.json.Value;
const slicer = @import("root.zig");

pub const Kind = enum { machine, process, filament };

const Preset = struct {
    path: []const u8,
    user: bool,
    /// Read, once it was asked for; null when it could not be.
    value: ?Value = null,
    read: bool = false,
};

pub const Error = error{
    /// It has no settings: it was never started and set up.
    NotSetUp,
    /// A profile asked for is not there, or cannot be read.
    NoProfile,
    OutOfMemory,
    Canceled,
};

pub const Presets = struct {
    a: Allocator,
    io: std.Io,
    /// Its own are packed: only the user's can be read, and what is
    /// installed is known by name alone.
    packed_: bool = false,
    named: std.EnumArray(Kind, std.array_hash_map.String(Preset)) = .initFill(.empty),
    conf: Value,
    /// The build plate it has selected, as its settings name it.
    plate: ?[]const u8 = null,

    /// `f`'s, all of it in `a` (an arena).
    pub fn read(io: std.Io, a: Allocator, data: []const u8, name: []const u8) Error!Presets {
        const cwd = std.Io.Dir.cwd();
        const text = cwd.readFileAlloc(io, try std.fmt.allocPrint(a, "{s}/{s}.conf", .{ data, name }), a, .limited(64 << 20)) catch |err| return only(err) orelse error.NotSetUp;
        // (Some versions write a checksum after it.)
        const end = std.mem.lastIndexOfScalar(u8, text, '}') orelse return error.NotSetUp;
        const conf = std.json.parseFromSliceLeaky(Value, a, text[0 .. end + 1], .{}) catch |err| return only(err) orelse error.NotSetUp;
        var p: Presets = .{ .a = a, .io = io, .conf = conf };
        try p.system(try std.fs.path.join(a, &.{ data, "system" }));
        try p.users(try std.fs.path.join(a, &.{ data, "user" }));
        p.plate = plateOf(conf);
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

    fn system(p: *Presets, dir: []const u8) Error!void {
        var d = std.Io.Dir.cwd().openDir(p.io, dir, .{ .iterate = true }) catch |err| return only(err) orelse {};
        defer d.close(p.io);
        var it = d.iterate();
        while (it.next(p.io) catch |err| return only(err) orelse {}) |e| {
            if (std.mem.endsWith(u8, e.name, ".opc")) p.packed_ = true;
            if (!std.mem.endsWith(u8, e.name, ".json")) continue;
            const vendor = e.name[0 .. e.name.len - ".json".len];
            const text = d.readFileAlloc(p.io, e.name, p.a, .limited(64 << 20)) catch |err| if (only(err)) |x| return x else continue;
            const v = std.json.parseFromSliceLeaky(Value, p.a, text, .{}) catch |err| if (only(err)) |x| return x else continue;
            for (std.enums.values(Kind)) |k| for (listIn(v, switch (k) {
                .machine => "machine_list",
                .process => "process_list",
                .filament => "filament_list",
            })) |x| {
                const n = stringIn(x, "name") orelse continue;
                const sub = stringIn(x, "sub_path") orelse continue;
                try p.named.getPtr(k).put(p.a, n, .{ .path = try std.fs.path.join(p.a, &.{ dir, vendor, sub }), .user = false });
            };
        }
        // (Both: its folder was left by the version before.)
        if (p.packed_) for (std.enums.values(Kind)) |k| p.named.getPtr(k).clearRetainingCapacity();
    }

    /// The user's own, of every account, the signed-in one's before others
    /// of its name.
    fn users(p: *Presets, dir: []const u8) Error!void {
        const account = stringIn(fieldIn(p.conf, "app"), "preset_folder") orelse "";
        var d = std.Io.Dir.cwd().openDir(p.io, dir, .{ .iterate = true }) catch |err| return only(err) orelse {};
        defer d.close(p.io);
        var w = try d.walk(p.a);
        defer w.deinit();
        while (w.next(p.io) catch |err| return only(err) orelse {}) |e| {
            if (e.kind != .file or !std.mem.endsWith(u8, e.basename, ".json")) continue;
            var parts = std.mem.tokenizeScalar(u8, e.path, std.fs.path.sep);
            const whose = parts.next() orelse continue;
            const kind = std.meta.stringToEnum(Kind, parts.next() orelse continue) orelse continue;
            const name = try p.a.dupe(u8, e.basename[0 .. e.basename.len - ".json".len]);
            const g = try p.named.getPtr(kind).getOrPut(p.a, name);
            if (g.found_existing and g.value_ptr.user and !(account.len > 0 and std.mem.eql(u8, whose, account))) continue;
            g.key_ptr.* = name;
            g.value_ptr.* = .{ .path = try std.fs.path.join(p.a, &.{ dir, e.path }), .user = true };
        }
    }

    /// What profile `name`'s own file holds.
    fn get(p: *Presets, kind: Kind, name: []const u8) Error!?Value {
        const x = p.named.getPtr(kind).getPtr(name) orelse return null;
        if (x.read) return x.value;
        const text = std.Io.Dir.cwd().readFileAlloc(p.io, x.path, p.a, .limited(16 << 20)) catch |err| if (only(err)) |e| return e else return null;
        x.read = true;
        const v = std.json.parseFromSliceLeaky(Value, p.a, text, .{}) catch |err| if (only(err)) |e| return e else return null;
        x.value = if (v == .object) v else null;
        return x.value;
    }

    /// Profile `name`'s setting `key`, its own or what it inherits.
    fn setting(p: *Presets, kind: Kind, name: []const u8, key: []const u8) Error!?Value {
        var n = name;
        for (0..deepest) |_| {
            const v = try p.get(kind, n) orelse return null;
            if (v.object.get(key)) |x| return x;
            n = stringIn(v, "inherits") orelse return null;
        }
        return null;
    }

    /// A longer line of profiles than any has: one that inherits itself.
    const deepest = 32;

    pub fn has(p: *Presets, kind: Kind, name: []const u8) bool {
        return p.named.getPtr(kind).contains(name);
    }

    /// Whether `name` can be sliced with: it is there, or its own are packed
    /// and cannot be asked.
    pub fn may(p: *Presets, kind: Kind, name: []const u8) bool {
        return name.len > 0 and (p.packed_ or p.has(kind, name));
    }

    /// The nearest profile of the slicer's own that `name` is or comes from.
    fn ancestor(p: *Presets, kind: Kind, name: []const u8) Error![]const u8 {
        var n = name;
        for (0..deepest) |_| {
            const x = p.named.getPtr(kind).get(n) orelse return n;
            if (!x.user) return n;
            const v = try p.get(kind, n) orelse return n;
            const up = stringIn(v, "inherits") orelse return n;
            if (up.len == 0) return n;
            n = up;
        }
        return n;
    }

    /// Whether process or filament `name` is for `printer`: it says so, or
    /// says nothing.
    fn suits(p: *Presets, kind: Kind, name: []const u8, printer: []const u8) Error!bool {
        const list = try p.setting(kind, name, "compatible_printers") orelse return true;
        if (list != .array or list.array.items.len == 0) return true;
        const from = try p.ancestor(.machine, printer);
        for (list.array.items) |x| if (x == .string and (std.mem.eql(u8, x.string, printer) or std.mem.eql(u8, x.string, from))) return true;
        return false;
    }

    /// A profile to choose, not one others are made from.
    fn offered(p: *Presets, kind: Kind, name: []const u8) Error!bool {
        if (p.named.getPtr(kind).get(name).?.user) return true;
        const v = try p.get(kind, name) orelse return false;
        return std.mem.eql(u8, stringIn(v, "instantiation") orelse "", "true");
    }

    const Names = std.array_hash_map.String(void);

    /// The printers the user has: those set up in the slicer, and their own.
    pub fn printers(p: *Presets) Error![]const []const u8 {
        var out: Names = .empty;
        const models = listIn(p.conf, "models");
        for (p.named.getPtr(.machine).keys()) |n| {
            if (!try p.offered(.machine, n)) continue;
            if (!p.named.getPtr(.machine).get(n).?.user and models.len > 0) {
                const v = (try p.get(.machine, n)).?;
                const model = stringIn(v, "printer_model") orelse continue;
                const nozzle = stringIn(v, "printer_variant") orelse continue;
                if (!isSetUp(models, model, nozzle)) continue;
            }
            try out.put(p.a, n, {});
        }
        if (p.packed_) {
            // (Its own printers are named so, all of them.)
            for (models) |x| {
                const model = stringIn(x, "model") orelse continue;
                var it = std.mem.tokenizeScalar(u8, stringIn(x, "nozzle_diameter") orelse "", ';');
                while (it.next()) |d| try out.put(p.a, try std.fmt.allocPrint(p.a, "{s} {s} nozzle", .{ model, std.mem.trim(u8, d, "\" ") }), {});
            }
            for (listIn(p.conf, "orca_presets")) |x| if (stringIn(x, "machine")) |n| try out.put(p.a, n, {});
        }
        return p.sorted(&out);
    }

    /// The processes for `printer`.
    pub fn processes(p: *Presets, printer: []const u8) Error![]const []const u8 {
        return p.forPrinter(.process, printer, false);
    }

    /// The filaments for `printer`: those the user has, or all there are
    /// when the slicer does not say.
    pub fn filaments(p: *Presets, printer: []const u8) Error![]const []const u8 {
        const mine = try p.forPrinter(.filament, printer, true);
        return if (mine.len > 0) mine else p.forPrinter(.filament, printer, false);
    }

    fn forPrinter(p: *Presets, kind: Kind, printer: []const u8, installed: bool) Error![]const []const u8 {
        var out: Names = .empty;
        const had = listIn(p.conf, "filaments");
        for (p.named.getPtr(kind).keys()) |n| {
            if (installed and !p.named.getPtr(kind).get(n).?.user and !holds(had, n)) continue;
            if (try p.offered(kind, n) and try p.suits(kind, n, printer)) try out.put(p.a, n, {});
        }
        if (p.packed_) {
            // What was last used with it, and the filaments installed: whom
            // those are for is in their names.
            for (listIn(p.conf, "orca_presets")) |x| if (std.mem.eql(u8, stringIn(x, "machine") orelse "", printer))
                if (stringIn(x, @tagName(kind))) |n| try out.put(p.a, n, {});
            if (kind == .filament) for (had) |x| if (x == .string) try out.put(p.a, x.string, {});
        }
        return p.sorted(&out);
    }

    fn sorted(_: *Presets, names: *Names) []const []const u8 {
        const all = names.keys();
        std.mem.sort([]const u8, all, {}, struct {
            fn less(_: void, x: []const u8, y: []const u8) bool {
                return std.ascii.lessThanIgnoreCase(x, y);
            }
        }.less);
        return all;
    }

    /// `wanted` with what it leaves open filled in: the slicer's own
    /// selection, then the printer's defaults. What is still empty could not
    /// be told.
    pub fn choose(p: *Presets, wanted: slicer.Choice) Error!slicer.Choice {
        var c = wanted;
        const now = fieldIn(p.conf, "presets");
        const selected = stringIn(now, "machine") orelse "";
        if (c.printer.len == 0 and !std.mem.eql(u8, selected, "Default Printer")) c.printer = selected;
        if (c.printer.len == 0) {
            const all = try p.printers();
            if (all.len > 0) c.printer = all[0];
        }
        if (c.printer.len == 0) return c;
        inline for (.{ Kind.process, Kind.filament }) |kind| {
            const to = &@field(c, @tagName(kind));
            if (to.*.len == 0) {
                // Selected with this printer, else last used with it; else
                // the same of the slicer's own printer it is made from.
                for ([_][]const u8{ c.printer, try p.ancestor(.machine, c.printer) }) |of| {
                    if (to.*.len > 0) break;
                    if (std.mem.eql(u8, selected, of)) to.* = switch (kind) {
                        .filament => first(fieldIn(now, "filaments")),
                        else => stringIn(now, "process") orelse "",
                    };
                    if (to.*.len == 0) for (listIn(p.conf, "orca_presets")) |x| {
                        if (std.mem.eql(u8, stringIn(x, "machine") orelse "", of)) to.* = stringIn(x, @tagName(kind)) orelse "";
                    };
                    // (Not one that went since, or for another printer.)
                    if (!p.may(kind, to.*) or !try p.suits(kind, to.*, c.printer)) to.* = "";
                }
                if (to.*.len == 0) if (try p.setting(.machine, c.printer, switch (kind) {
                    .filament => "default_filament_profile",
                    else => "default_print_profile",
                })) |v| {
                    to.* = first(v);
                };
                if (to.*.len > 0 and !p.may(kind, to.*)) to.* = "";
            }
        }
        return c;
    }

    /// The bed of `printer`, its low and high corners, mm; null: not known.
    pub fn bed(p: *Presets, printer: []const u8) Error!?[2][2]f64 {
        const v = try p.setting(.machine, printer, "printable_area") orelse return null;
        if (v != .array or v.array.items.len == 0) return null;
        var b: [2][2]f64 = .{ @splat(std.math.inf(f64)), @splat(-std.math.inf(f64)) };
        for (v.array.items) |x| {
            var it = std.mem.splitScalar(u8, if (x == .string) x.string else return null, 'x');
            for (0..2) |k| {
                const q = std.fmt.parseFloat(f64, it.next() orelse return null) catch return null;
                b[0][k] = @min(b[0][k], q);
                b[1][k] = @max(b[1][k], q);
            }
        }
        return b;
    }

    /// Profile `name` whole, as the command line takes it: with all it
    /// inherits and includes; where the slicer puts them together itself,
    /// one that inherits it. It is then called `as`.
    pub fn whole(p: *Presets, kind: Kind, name: []const u8, as: []const u8) Error!Value {
        var out: Value = undefined;
        const mine = p.named.getPtr(kind).contains(name);
        if (!p.packed_ and !mine) return error.NoProfile;
        if (!mine) {
            out = .{ .object = .empty };
            try out.object.put(p.a, "inherits", .{ .string = name });
        } else {
            out = if (p.packed_)
                .{ .object = try ((try p.get(kind, name)) orelse return error.NoProfile).object.clone(p.a) }
            else
                .{ .object = try p.flat(kind, name, 0) };
            // (By whose name it is known whom a process is for.)
            if (!p.packed_) try out.object.put(p.a, "inherits", .{ .string = try p.ancestor(kind, name) });
        }
        const id: Value = .{ .string = as };
        try out.object.put(p.a, "type", .{ .string = @tagName(kind) });
        try out.object.put(p.a, "from", .{ .string = "User" });
        try out.object.put(p.a, "name", id);
        if (out.object.get("version") == null) try out.object.put(p.a, "version", .{ .string = "2.0.0.0" });
        switch (kind) {
            .machine => try out.object.put(p.a, "printer_settings_id", id),
            .process => try out.object.put(p.a, "print_settings_id", id),
            .filament => {
                var list: std.json.Array = .init(p.a);
                try list.append(id);
                try out.object.put(p.a, "filament_settings_id", .{ .array = list });
            },
        }
        return out;
    }

    fn flat(p: *Presets, kind: Kind, name: []const u8, depth: usize) Error!std.json.ObjectMap {
        const own = try p.get(kind, name) orelse return .empty;
        var out: std.json.ObjectMap = .empty;
        if (depth < deepest) {
            const up = stringIn(own, "inherits") orelse "";
            if (up.len > 0) out = try p.flat(kind, up, depth + 1);
            for (listIn(own, "include")) |x| if (x == .string) {
                var it = (try p.flat(kind, x.string, depth + 1)).iterator();
                while (it.next()) |e| try out.put(p.a, e.key_ptr.*, e.value_ptr.*);
            };
        }
        var it = own.object.iterator();
        while (it.next()) |e| try out.put(p.a, e.key_ptr.*, e.value_ptr.*);
        for ([_][]const u8{ "inherits", "include", "instantiation", "setting_id", "description" }) |k| _ = out.orderedRemove(k);
        return out;
    }
};

/// The build plate selected, by the number the `.conf` has it as.
fn plateOf(conf: Value) ?[]const u8 {
    const now = stringIn(fieldIn(conf, "presets"), "machine") orelse "";
    var n = stringIn(fieldIn(conf, "app"), "curr_bed_type") orelse stringIn(conf, "curr_bed_type") orelse "";
    for (listIn(conf, "orca_presets")) |x| if (std.mem.eql(u8, stringIn(x, "machine") orelse "", now)) {
        n = stringIn(x, "curr_bed_type") orelse n;
    };
    // (The rest are numbered otherwise by the two.)
    const names = [_][]const u8{ "Cool Plate", "Engineering Plate", "High Temp Plate", "Textured PEI Plate" };
    const k = std.fmt.parseInt(usize, n, 10) catch return null;
    return if (k >= 1 and k <= names.len) names[k - 1] else null;
}

/// Whether `models` (the `.conf`'s) have printer `model` with a `nozzle`.
fn isSetUp(models: []const Value, model: []const u8, nozzle: []const u8) bool {
    for (models) |x| {
        if (!std.mem.eql(u8, stringIn(x, "model") orelse "", model)) continue;
        var it = std.mem.tokenizeScalar(u8, stringIn(x, "nozzle_diameter") orelse "", ';');
        while (it.next()) |d| if (std.mem.eql(u8, std.mem.trim(u8, d, "\" "), nozzle)) return true;
    }
    return false;
}

fn holds(list: []const Value, name: []const u8) bool {
    for (list) |x| if (x == .string and std.mem.eql(u8, x.string, name)) return true;
    return false;
}

/// `v`, or the first of it.
fn first(v: Value) []const u8 {
    return switch (v) {
        .string => |s| s,
        .array => |l| if (l.items.len > 0 and l.items[0] == .string) l.items[0].string else "",
        else => "",
    };
}

fn fieldIn(v: Value, key: []const u8) Value {
    return if (v == .object) v.object.get(key) orelse .null else .null;
}

fn listIn(v: Value, key: []const u8) []const Value {
    const x = fieldIn(v, key);
    return if (x == .array) x.array.items else &.{};
}

pub fn stringIn(v: Value, key: []const u8) ?[]const u8 {
    const x = fieldIn(v, key);
    return if (x == .string) x.string else null;
}

test "profiles put together, and chosen for a printer" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "system/V/machine", "system/V/process", "system/V/filament", "user/default/process", "user/default/filament/base" }) |d| try tmp.dir.createDirPath(io, d);
    for ([_][2][]const u8{
        .{
            "S.conf",
            \\{"app": {"curr_bed_type": "4"}, "presets": {"machine": "One 0.4 nozzle", "process": "Gone", "filaments": ["PLA @One"]},
            \\ "models": [{"vendor": "V", "model": "One", "nozzle_diameter": "\"0.4\";\"0.6\""}], "filaments": ["PLA @One"]}
            \\# MD5 checksum 00
        },
        .{
            "system/V.json",
            \\{"machine_list": [{"name": "common", "sub_path": "machine/common.json"}, {"name": "One 0.4 nozzle", "sub_path": "machine/one.json"}, {"name": "Two 0.4 nozzle", "sub_path": "machine/two.json"}],
            \\ "process_list": [{"name": "base", "sub_path": "process/base.json"}, {"name": "Fine @One", "sub_path": "process/fine.json"}, {"name": "Fine @Two", "sub_path": "process/fine2.json"}],
            \\ "filament_list": [{"name": "PLA @One", "sub_path": "filament/pla.json"}, {"name": "ABS @One", "sub_path": "filament/abs.json"}, {"name": "fans", "sub_path": "filament/fans.json"}]}
        },
        .{ "system/V/machine/common.json", "{\"gcode_flavor\": \"marlin\", \"printable_height\": \"250\", \"printable_area\": [\"0x0\", \"256x0\", \"256x250\", \"0x250\"]}" },
        .{ "system/V/machine/one.json", "{\"inherits\": \"common\", \"instantiation\": \"true\", \"printer_model\": \"One\", \"printer_variant\": \"0.4\", \"default_print_profile\": \"Fine @One\", \"printable_height\": \"200\"}" },
        .{ "system/V/machine/two.json", "{\"inherits\": \"common\", \"instantiation\": \"true\", \"printer_model\": \"Two\", \"printer_variant\": \"0.4\"}" },
        .{ "system/V/process/base.json", "{\"wall_loops\": \"2\", \"layer_height\": \"0.2\"}" },
        .{ "system/V/process/fine.json", "{\"inherits\": \"base\", \"instantiation\": \"true\", \"layer_height\": \"0.1\", \"compatible_printers\": [\"One 0.4 nozzle\"]}" },
        .{ "system/V/process/fine2.json", "{\"inherits\": \"base\", \"instantiation\": \"true\", \"compatible_printers\": [\"Two 0.4 nozzle\"]}" },
        .{ "system/V/filament/fans.json", "{\"fan\": \"1\", \"temperature\": \"1\"}" },
        .{ "system/V/filament/pla.json", "{\"include\": [\"fans\"], \"instantiation\": \"true\", \"temperature\": \"210\"}" },
        .{ "system/V/filament/abs.json", "{\"instantiation\": \"true\"}" },
        .{ "user/default/process/Mine.json", "{\"inherits\": \"Fine @One\", \"name\": \"Mine\", \"wall_loops\": \"5\"}" },
        .{ "user/default/filament/base/My PLA.json", "{\"name\": \"My PLA\"}" },
    }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    const eql = std.testing.expectEqualStrings;

    var p: Presets = try .read(io, a, root, "S");
    try eql("Textured PEI Plate", p.plate.?);
    // Only the printer set up; only its processes, the user's own that comes
    // from one of them too; only the filaments the user has.
    const printers = try p.printers();
    try std.testing.expectEqual(1, printers.len);
    try eql("One 0.4 nozzle", printers[0]);
    const processes = try p.processes(printers[0]);
    try std.testing.expectEqual(2, processes.len);
    try eql("Fine @One", processes[0]);
    try eql("Mine", processes[1]);
    const filaments = try p.filaments(printers[0]);
    try std.testing.expectEqual(2, filaments.len);
    try eql("My PLA", filaments[0]);
    // The process selected went since: the printer's default.
    try std.testing.expectEqual([2][2]f64{ .{ 0, 0 }, .{ 256, 250 } }, (try p.bed("One 0.4 nozzle")).?);
    const c = try p.choose(.{});
    try eql("One 0.4 nozzle", c.printer);
    try eql("Fine @One", c.process);
    try eql("PLA @One", c.filament);

    const mine = (try p.whole(.process, "Mine", "G")).object;
    try eql("5", mine.get("wall_loops").?.string);
    try eql("0.1", mine.get("layer_height").?.string);
    try eql("Fine @One", mine.get("inherits").?.string);
    try eql("G", mine.get("name").?.string);
    const pla = (try p.whole(.filament, "PLA @One", "G")).object;
    try eql("1", pla.get("fan").?.string);
    try eql("210", pla.get("temperature").?.string);
    try std.testing.expectError(error.NoProfile, p.whole(.process, "Gone", "G"));
    try std.testing.expectError(error.NotSetUp, Presets.read(io, a, root, "Other"));
}
