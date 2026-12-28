//! A plan's bed sliced by the slicer installed here (Mnemopyx, 2026-12-28:
//! "CLI integration for Bambu and Orca"): what stands on it put on a plate as
//! it stands, sliced in the background with the user's own profiles
//! (`lib/slicer`), and the G-code taken into the plan as its machine
//! program, where the simulation and the comparison with the design are
//! (`programs.zig`). Sliced again, that program is replaced.
//!
//! Which slicer and which of its profiles is the plan's (`Plan.slicing`),
//! in its Properties here; where a slicer is, when it is not found, is this
//! computer's.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const slicer = @import("graven_slicer");
const occt3d = @import("graven_occt3d");
const app = @import("main.zig");
const beds = @import("beds.zig");
const canvas_run = @import("canvas/run.zig");
const doc = @import("doc.zig");
const i18n = @import("i18n.zig");
const laying = @import("laying.zig");
const manufacture_view = @import("manufacture_view.zig");
const off_thread = @import("off_thread.zig");
const programs = @import("programs.zig");
const redraw = @import("redraw.zig");
const ribbon_tiles = @import("ribbon_tiles.zig");
const settings_file = @import("settings.zig");
const ui = @import("graven_ui");
const words = @import("words.zig");
const geom = layout.geom;
const gcode = layout.gcode;
const manufacture = layout.model.manufacture;
const ObjectId = layout.model.ObjectId;
const refId = layout.model.refId;

const slicers = std.enums.values(slicer.Slicer);

/// The programs the user named, for slicers not found; owned.
var named: std.EnumArray(slicer.Slicer, ?[]u8) = .initFill(null);

fn settingOf(s: slicer.Slicer) []const u8 {
    return switch (s) {
        .bambu => "slicers.bambu",
        .orca => "slicers.orca",
        .prusa => "slicers.prusa",
    };
}

/// Reads the settings (`loadPrefs`).
pub fn load(ps: *const settings_file.Store) void {
    for (slicers) |s| if (ps.get(settingOf(s))) |v| if (v == .string and v.string.len > 0) {
        named.set(s, doc.state.gpa.dupe(u8, v.string) catch null);
    };
}

fn nameProgram(s: slicer.Slicer, path: []const u8) void {
    if (named.get(s)) |x| doc.state.gpa.free(x);
    named.set(s, if (path.len == 0) null else doc.state.gpa.dupe(u8, path) catch null);
    if (app.prefs_store) |*ps| {
        ps.put(settingOf(s), .{ .string = named.get(s) orelse "" }, .local);
        if (ps.save(dvui.io)) |msg| app.tell(msg);
    }
}

/// Which slicer, with which profiles, by which programs: what both jobs
/// are asked with, all of it their own.
const Asked = struct {
    slicer: ?slicer.Slicer,
    choice: slicer.Choice,
    programs: std.EnumArray(slicer.Slicer, ?[]const u8),

    fn of(a: std.mem.Allocator, s: manufacture.Slicing) !Asked {
        var own: std.EnumArray(slicer.Slicer, ?[]const u8) = .initFill(null);
        for (slicers) |x| if (named.get(x)) |p| own.set(x, try a.dupe(u8, p));
        return .{
            .slicer = switch (s.slicer) {
                .any => null,
                .bambu => .bambu,
                .orca => .orca,
                .prusa => .prusa,
            },
            .choice = .{ .printer = try a.dupe(u8, s.printer), .process = try a.dupe(u8, s.process), .filament = try a.dupe(u8, s.filament) },
            .programs = own,
        };
    }

    /// The slicer asked for, or the first there is.
    fn find(x: Asked, io: std.Io, a: std.mem.Allocator) !?slicer.Found {
        if (x.slicer) |s| return slicer.find(io, a, s, x.programs.get(s));
        for (slicers) |s| if (try slicer.find(io, a, s, x.programs.get(s))) |f| return f;
        return null;
    }

    fn key(s: manufacture.Slicing) u64 {
        var h: std.hash.Wyhash = .init(@backingInt(s.slicer));
        for ([_][]const u8{ s.printer, s.process, s.filament }) |t| {
            h.update(t);
            h.update("\x00");
        }
        for (slicers) |x| {
            h.update(named.get(x) orelse "");
            h.update("\x00");
        }
        return h.final();
    }
};

// What there is to slice with ------------------------------------------------

/// The slicers here and the profiles of the one asked for, read for the
/// plan's Properties.
const Looking = struct {
    arena: std.heap.ArenaAllocator,
    asked: Asked,
    key: u64,

    pub const name = "slicer profiles";
    pub const Result = struct {
        arena: std.heap.ArenaAllocator,
        key: u64,
        there: std.EnumArray(slicer.Slicer, bool) = .initFill(false),
        /// The one used; null: none is here.
        slicer: ?slicer.Slicer = null,
        set_up: bool = false,
        printers: []const []const u8 = &.{},
        processes: []const []const u8 = &.{},
        filaments: []const []const u8 = &.{},
        /// Chosen, and what it is when nothing is (`Presets.choose`).
        choice: slicer.Choice = .{},
        by_itself: slicer.Choice = .{},
    };

    pub fn run(w: *Looking, t: *jobs.Task) !Result {
        var r: Result = .{ .arena = .init(t.host.gpa), .key = w.key };
        errdefer r.arena.deinit();
        const a = r.arena.allocator();
        const io = t.host.io;
        try t.outside("reading the slicer's profiles");
        for (slicers) |s| r.there.set(s, try slicer.find(io, a, s, w.asked.programs.get(s)) != null);
        if (try w.asked.find(io, a)) |f| {
            r.slicer = f.slicer;
            if (slicer.Presets.read(io, a, f)) |got| {
                var p = got;
                r.set_up = true;
                r.printers = try p.printers();
                try t.back();
                const c = w.asked.choice;
                r.choice = try p.choose(c);
                r.by_itself = .{
                    .printer = (try p.choose(.{})).printer,
                    .process = (try p.choose(.{ .printer = r.choice.printer })).process,
                    .filament = (try p.choose(.{ .printer = r.choice.printer, .process = c.process })).filament,
                };
                try t.back();
                r.processes = try p.processes(r.choice.printer);
                try t.back();
                r.filaments = try p.filaments(r.choice.printer, r.choice.process);
            } else |err| if (err != error.NotSetUp) return err;
        }
        try t.back();
        return r;
    }

    pub fn deinit(w: *Looking) void {
        w.arena.deinit();
    }

    pub fn drop(r: *Result) void {
        r.arena.deinit();
    }
};

var look_lane: ?jobs.Lane(Looking) = null;
var seen: ?Looking.Result = null;
var looking_for: ?u64 = null;
/// When it was last looked for: a profile saved in the slicer meanwhile is
/// found by looking again.
var looked_ns: i128 = 0;
const look_again_ns = 20 * std.time.ns_per_s;

/// What there is for `s`; what was last seen while it is looked for.
fn available(s: manufacture.Slicing) ?*const Looking.Result {
    if (look_lane == null) look_lane = .init(off_thread.host());
    while (look_lane.?.take()) |d| {
        const r = d.result catch {
            looking_for = null;
            continue;
        };
        if (seen) |*was| Looking.drop(was);
        seen = r;
        looking_for = null;
    }
    const key = Asked.key(s);
    const now = dvui.frameTimeNS();
    const have = if (seen) |r| r.key == key else false;
    if ((!have or now - looked_ns > look_again_ns) and looking_for != key) look: {
        var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
        const asked = Asked.of(arena.allocator(), s) catch {
            arena.deinit();
            break :look;
        };
        looking_for = key;
        looked_ns = now;
        _ = look_lane.?.post(.{ .arena = arena, .asked = asked, .key = key }) catch {
            looking_for = null;
        };
    }
    return if (seen) |*r| r else null;
}

// Slicing ------------------------------------------------------------------

/// Something printed, and where its own frame's origin is from the middle of
/// its bed, mm.
const Stood = struct { id: ObjectId, at: geom.Point };

const Work = struct {
    arena: std.heap.ArenaAllocator,
    plan: ObjectId,
    /// The document laid out, held; none once let go.
    laid: ?*layout.laid.Laid,
    asked: Asked,
    panels: []const Stood,
    objects: []const layout.produce.PrintedMesh,
    objects_at: []const geom.Point,
    /// The bed's middle in the plan, and its size.
    middle: geom.Point,
    size: [2]f64,

    pub const name = "slicing";

    pub const Result = struct {
        arena: std.heap.ArenaAllocator,
        plan: ObjectId,
        slicer: ?slicer.Slicer = null,
        choice: slicer.Choice = .{},
        got: Got = .none_here,
        ns: u64 = 0,
    };

    const Got = union(enum) {
        none_here,
        not_set_up,
        /// No printer, process or filament could be told.
        nothing_chosen: []const u8,
        /// A profile chosen that is gone.
        gone: []const u8,
        nothing_printed,
        /// The slicer's words.
        refused: []const u8,
        /// Sliced, but Graven cannot read the G-code: why.
        unread: []const u8,
        sliced: struct {
            bytes: []const u8,
            dialect: gcode.Dialect,
            /// Its origin in the plan, mm.
            at: geom.Point,
            seconds: ?f64,
            square: bool,
            /// Colours its printer has no filament for.
            left: usize,
        },
    };

    pub fn run(w: *Work, t: *jobs.Task) !Result {
        const from = t.host.now(t.host.io);
        var r: Result = .{ .arena = .init(t.host.gpa), .plan = w.plan };
        errdefer r.arena.deinit();
        r.got = try w.slice(t, &r);
        r.ns = t.host.now(t.host.io) - from;
        return r;
    }

    fn slice(w: *Work, t: *jobs.Task, r: *Result) !Got {
        const gpa = t.host.gpa;
        const io = t.host.io;
        const keep = r.arena.allocator();
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        const a = scratch.allocator();

        try t.outside("reading the slicer's profiles");
        const f = try w.asked.find(io, a) orelse return .none_here;
        r.slicer = f.slicer;
        var p = slicer.Presets.read(io, a, f) catch |err| switch (err) {
            error.NotSetUp => return .not_set_up,
            else => |e| return e,
        };
        const c = try p.choose(w.asked.choice);
        inline for (.{ .{ "printer", "a printer", .machine }, .{ "process", "print settings", .process }, .{ "filament", "a filament", .filament } }) |x| {
            const chosen = @field(c, x[0]);
            if (chosen.len == 0) return .{ .nothing_chosen = x[1] };
            if (!p.may(x[2], chosen)) return .{ .gone = try keep.dupe(u8, chosen) };
            @field(r.choice, x[0]) = try keep.dupe(u8, chosen);
        }
        // Its bed's middle is the plan's: as large, where it does not say.
        const area = try p.bed(c.printer) orelse [2][2]f64{ .{ 0, 0 }, w.size };
        const centre: geom.Point = .{ .x = (area[0][0] + area[1][0]) / 2, .y = (area[0][1] + area[1][1]) / 2 };
        try t.back();

        var plate: layout.produce.Plate = .{ .a = a };
        try w.fill(t, &plate, centre);
        if (plate.parts.items.len == 0) return .nothing_printed;
        // A printer with fewer filaments than there are colours prints the
        // rest in its first.
        const most = p.slots(c.printer) orelse plate.colours.items.len;
        const colours = try a.alloc([3]u8, @min(most, plate.colours.items.len));
        for (colours, plate.colours.items[0..colours.len]) |*d, x| d.* = .{ x.color.r, x.color.g, x.color.b };

        try t.outside("handing the plate to the slicer");
        const dir = try slicer.makeFolder(io, a);
        defer slicer.clear(io, dir);
        try slicer.putPlate(io, a, dir, try plate.threeMf("Graven", if (f.slicer == .prusa) .ranges else .parts, most));
        const argv = slicer.command(io, a, f, &p, c, colours, dir) catch |err| switch (err) {
            error.NoProfile => return .{ .gone = r.choice.process },
            else => |e| return e,
        };
        const ran = t.program(a, "waiting for the slicer", argv, dir) catch |err| switch (err) {
            error.Canceled, error.OutOfMemory => |e| return e,
            else => |e| return .{ .refused = try std.fmt.allocPrint(keep, "it could not be started ({s})", .{@errorName(e)}) },
        };
        const bytes = switch (try slicer.outcome(io, keep, dir, ran.ok, ran.said)) {
            .failed => |why| return .{ .refused = why },
            .sliced => |b| b,
        };
        try t.back();

        try t.at("reading the slicer's G-code");
        var diag: gcode.Diag = .{};
        const text = gcode.source(a, bytes, &diag) catch |err| return unread(keep, err, &diag);
        const dialect = gcode.detect(text);
        const made = gcode.read(a, text, .{ .dialect = dialect, .stop = .{ .ctx = t, .asked = jobs.Task.hook } }, &diag) catch |err| return unread(keep, err, &diag);
        return .{ .sliced = .{
            .bytes = bytes,
            .dialect = dialect,
            .at = .{ .x = w.middle.x - centre.x + made.nozzle[0], .y = w.middle.y - centre.y + made.nozzle[1] },
            .seconds = made.slicer_seconds,
            .square = plate.square,
            .left = plate.colours.items.len - colours.len,
        } };
    }

    fn unread(keep: std.mem.Allocator, err: gcode.Error, diag: *const gcode.Diag) !Got {
        if (err != error.Unsupported) return err;
        return .{ .unread = diag.message(try keep.alloc(u8, 256)) };
    }

    /// Everything on the bed put on `plate`, whose middle is at `centre`;
    /// the layout is then let go.
    fn fill(w: *Work, t: *jobs.Task, plate: *layout.produce.Plate, centre: geom.Point) !void {
        const gpa = t.host.gpa;
        const laid = w.laid.?;
        defer {
            laid.release();
            w.laid = null;
        }
        try t.at("making what is printed");
        const faces = try laid.ownFaces(gpa);
        defer layout.laid.freeFaces(gpa, faces);
        const m = &laid.model;
        const plan = m.plans.items[m.planIndex(w.plan) orelse return].*;
        var rounding: occt3d.Rounding = .{ .gpa = gpa, .stop = .{ .ctx = t, .asked = jobs.Task.hook } };
        for (try layout.produce.printsOf(gpa, plate.a, m, plan, laid.placed.items, faces)) |x| {
            try t.at("making what is printed");
            for (w.panels) |s| if (s.id == x.panel) try plate.addPrint(x, .{ .x = s.at.x + centre.x, .y = s.at.y + centre.y }, rounding.rounder());
        }
        for (w.objects, w.objects_at) |o, at| {
            try t.at("making what is printed");
            try plate.addObject(o, .{ .x = at.x + centre.x, .y = at.y + centre.y });
        }
    }

    pub fn deinit(w: *Work) void {
        if (w.laid) |l| l.release();
        w.arena.deinit();
    }

    pub fn drop(r: *Result) void {
        r.arena.deinit();
    }
};

var lane: ?jobs.Lane(Work) = null;
/// The plan being sliced, or waiting for the canvas to be laid out.
var slicing: ?ObjectId = null;
var waiting = false;

/// Whether plan `id` is being sliced.
pub fn busy(id: ObjectId) bool {
    return slicing == id;
}

/// Slices plan `id`'s bed as the document is now, in the background.
pub fn slicePlan(id: ObjectId) void {
    stop();
    canvas_run.settle();
    slicing = id;
    if (!laying.current()) {
        waiting = laying.behind();
        if (waiting) return;
        slicing = null;
        return app.sayFmt(.warning, "The plan could not be sliced: the canvas could not be laid out. ", .{});
    }
    begin(id) catch |err| {
        slicing = null;
        app.sayFmt(.warning, "The plan could not be sliced ({s}). ", .{@errorName(err)});
    };
}

pub fn stop() void {
    if (lane) |*l| l.cancel();
    slicing = null;
    waiting = false;
}

fn begin(id: ObjectId) !void {
    const m = &doc.state.model;
    const plan = m.plans.items[m.planIndex(id) orelse return error.NoPlan].*;
    var on: ?beds.Bed = null;
    var more: usize = 0;
    for (beds.of(plan).beds) |b| {
        const pr = m.profileById(refId(plan.operations[b.op].process)) orelse continue;
        if (pr.kind() != .fdm) continue;
        if (on == null) on = b else more += 1;
    }
    const bed = on orelse {
        slicing = null;
        return app.sayFmt(.warning, "{s} prints nothing on a bed: there is nothing to slice. ", .{plan.name});
    };
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    const where = beds.of(plan);
    const middle: geom.Point = .{ .x = (bed.box.x0 + bed.box.x1) / 2, .y = (bed.box.y0 + bed.box.y1) / 2 };
    var panels: std.ArrayList(Stood) = .empty;
    var objects: std.ArrayList(layout.produce.PrintedMesh) = .empty;
    var objects_at: std.ArrayList(geom.Point) = .empty;
    for (bed.on) |one| if (m.panelIndex(one)) |pi| {
        const o = beds.origin(where, pi);
        try panels.append(a, .{ .id = one, .at = .{ .x = o.x - middle.x, .y = o.y - middle.y } });
    };
    for (plan.operations[bed.op].objects) |o| {
        const g = m.generatedPtr(refId(o.object)) orelse continue;
        if (std.mem.indexOfScalar(ObjectId, bed.on, g.id) == null) continue;
        try objects.append(a, try manufacture_view.printedObject(a, bed.op, o) orelse continue);
        const by = where.by(g.id);
        try objects_at.append(a, .{ .x = g.at.x + by.x - middle.x, .y = g.at.y + by.y - middle.y });
    }
    const asked: Asked = try .of(a, plan.slicing);
    if (lane == null) lane = .init(off_thread.host());
    // (All of it the lane's from here on, whether or not it can be posted.)
    const work: Work = .{ .arena = arena, .plan = id, .laid = doc.state.laid.?.hold(), .asked = asked, .panels = panels.items, .objects = objects.items, .objects_at = objects_at.items, .middle = middle, .size = .{ bed.size.w, bed.size.d } };
    arena = .init(doc.state.gpa);
    _ = try lane.?.post(work);
    if (more > 0)
        app.sayFmt(.info, "Slicing the first of {s}'s {d} beds. ", .{ plan.name, more + 1 })
    else
        app.sayFmt(.info, "Slicing {s}. ", .{plan.name});
}

/// Once a frame: what waited for the canvas begun, and what was sliced taken
/// into its plan.
pub fn takeSliced() void {
    if (waiting and !laying.behind() and !canvas_run.trying()) {
        waiting = false;
        if (slicing) |id| slicePlan(id);
    }
    const l = if (lane) |*l| l else return;
    while (l.take()) |d| {
        slicing = null;
        var r = d.result catch |err| {
            app.sayFmt(.warning, "The plan could not be sliced ({s}). ", .{@errorName(err)});
            continue;
        };
        defer Work.drop(&r);
        give(&r);
        redraw.ask();
    }
}

fn give(r: *const Work.Result) void {
    const with = if (r.slicer) |s| s.label() else "";
    switch (r.got) {
        .none_here => app.sayFmt(.warning, "No slicer was found here: install Bambu Studio, OrcaSlicer or PrusaSlicer, or say where it is in the plan's Properties. ", .{}),
        .not_set_up => app.sayFmt(.warning, "{s} has no settings yet: start it once and choose your printer. ", .{with}),
        .nothing_chosen => |what| app.sayFmt(.warning, "Choose {s} for {s} in the plan's Properties: it has none selected. ", .{ i18n.text(what), with }),
        .gone => |which| app.sayFmt(.warning, "{s} has no profile called {s} any more: choose another in the plan's Properties. ", .{ with, which }),
        .nothing_printed => app.sayFmt(.warning, "Nothing on the bed could be made to print. ", .{}),
        .refused => |why| if (why.len > 0)
            app.sayFmt(.warning, "{s} did not slice it: {s} ", .{ with, why })
        else
            app.sayFmt(.warning, "{s} did not slice it, and did not say why. ", .{with}),
        .unread => |why| app.sayFmt(.warning, "{s} sliced it, but its G-code could not be read. {s} ", .{ with, why }),
        .sliced => |x| {
            programs.takeSliced(r.plan, .{ .bytes = x.bytes, .dialect = x.dialect, .at = x.at }) catch |err| return app.sayFmt(.warning, "The sliced program could not be added ({s}). ", .{@errorName(err)});
            const secs = @as(f64, @floatFromInt(r.ns)) / 1e9;
            if (x.left > 0)
                app.sayFmt(.warning, "Sliced by {s} in {d:.1} s, but {s} prints with fewer filaments than there are colors: {d} of them will be printed in the first. ", .{ with, secs, r.choice.printer, x.left })
            else if (x.square)
                app.sayFmt(.warning, "Sliced by {s} in {d:.1} s, but some rounded edges were left square. ", .{ with, secs })
            else if (x.seconds) |s|
                app.sayFmt(.info, "Sliced by {s} in {d:.1} s for {s}: {d} min to print. ", .{ with, secs, r.choice.printer, @as(u64, @intFromFloat(@ceil(s / 60))) })
            else
                app.sayFmt(.info, "Sliced by {s} in {d:.1} s for {s}. ", .{ with, secs, r.choice.printer });
        },
    }
}

// The plan's Properties ------------------------------------------------------

/// Plan `id`'s slicing: by what, with which profiles, and the button.
pub fn section(id: ObjectId, p: manufacture.Plan) void {
    const ar = dvui.currentWindow().arena();
    app.heading("Slicing", .{}, 2500);
    const saved_group = app.pushGroup("plan");
    defer app.popGroup(saved_group);
    app.keyButton(@src(), if (busy(id)) "stop-slicing" else "slice", 0, .{ .expand = .horizontal, .id_extra = 2501 });
    const r = available(p.slicing) orelse return app.propText("Slicer", "{s}", .{i18n.text("looking for it…")}, 2502);

    // The slicer: the first there is, unless the plan says.
    var names: std.ArrayList([]const u8) = .empty;
    const auto = for (slicers) |s| {
        if (r.there.get(s)) break s.label();
    } else i18n.text("none found");
    names.append(ar, words.fmt("As installed ({s})", .{auto})) catch return;
    for (slicers) |s| names.append(ar, if (r.there.get(s)) s.label() else words.fmt("{s} (not found)", .{s.label()})) catch return;
    if (app.choiceRow("Slicer", names.items, @backingInt(p.slicing.slicer), 2503)) |k| {
        // (Another's profiles are not this one's.)
        return change(id, p, .{ .slicer = @fromBackingInt(@intCast(k)) });
    }
    const s = r.slicer orelse switch (p.slicing.slicer) {
        .any, .bambu => slicer.Slicer.bambu,
        .orca => .orca,
        .prusa => .prusa,
    };
    if (r.slicer == null or named.get(s) != null) {
        const now = named.get(s) orelse "";
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 2504 });
        defer row.deinit();
        app.propName("Its program");
        if (@import("fields.zig").textField(@src(), now, .{ .expand = .horizontal, .id_extra = 2504 }, .{ .placeholder = words.fmt("path of {s}", .{s.label()}) }, struct {
            fn no(_: []const u8) ?[]const u8 {
                return null;
            }
        }.no)) |path| return nameProgram(s, path);
    }
    if (r.slicer == null) return;
    if (!r.set_up) return app.propText("Its profiles", "{s}", .{i18n.text("none yet: start it once and choose your printer")}, 2505);

    inline for (.{
        .{ "printer", "Printer", "printers" },
        .{ "process", "Print settings", "processes" },
        .{ "filament", "Filament", "filaments" },
    }, 0..) |x, n| {
        const now = @field(p.slicing, x[0]);
        const own = @field(r.by_itself, x[0]);
        const all = @field(r, x[2]);
        var list: std.ArrayList([]const u8) = .empty;
        list.append(ar, if (own.len > 0) words.fmt("As selected ({s})", .{own}) else i18n.text("None selected")) catch return;
        list.appendSlice(ar, all) catch return;
        var at: usize = 0;
        if (now.len > 0) {
            at = for (all, 1..) |o, k| {
                if (std.mem.eql(u8, o, now)) break k;
            } else list.items.len;
            // (Gone from the slicer, or for another printer: still shown.)
            if (at == list.items.len) list.append(ar, now) catch return;
        }
        if (app.choiceRow(x[1], list.items, at, 2506 + n)) |k| {
            var c = p.slicing;
            @field(c, x[0]) = if (k == 0) "" else list.items[k];
            // Another printer has other print settings and filaments.
            if (n == 0) {
                c.process = "";
                c.filament = "";
            }
            return change(id, p, c);
        }
    }
}

fn change(id: ObjectId, p: manufacture.Plan, to: manufacture.Slicing) void {
    var n = p;
    n.slicing = to;
    app.act(.setPlan, .{ id, n }) catch {};
}

pub fn canSlice(p: manufacture.Plan) bool {
    return manufacture_view.printsFilament(p);
}

/// The ribbon's: Slice for a plan that prints, Stop in its place while it is
/// sliced.
pub const states = std.StaticStringMap(ribbon_tiles.StateFn).initComptime(.{
    .{ "plan.slice", state },
    .{ "plan.stop-slicing", state },
});

fn state(t: *const ui.Tile) ribbon_tiles.State {
    const c = manufacture_view.contextPlan() orelse return .{ .shown = false };
    const stops = std.mem.eql(u8, t.name, "plan.stop-slicing");
    return .{ .shown = canSlice(c.plan) and busy(c.id) == stops };
}

pub const handlers = [_]app.ButtonHandler{
    app.handler("plan.slice", struct {
        fn f(_: i32) void {
            const c = manufacture_view.contextPlan() orelse return;
            slicePlan(c.id);
        }
    }.f),
    app.handler("plan.stop-slicing", struct {
        fn f(_: i32) void {
            stop();
            app.sayFmt(.info, "Stopped slicing. ", .{});
        }
    }.f),
};

/// At the end, before the host it works on.
pub fn deinit() void {
    if (lane) |*l| l.deinit();
    lane = null;
    if (look_lane) |*l| l.deinit();
    look_lane = null;
    if (seen) |*r| Looking.drop(r);
    seen = null;
    for (slicers) |s| {
        if (named.get(s)) |x| doc.state.gpa.free(x);
        named.set(s, null);
    }
}
