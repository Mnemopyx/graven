//! Machine programs (G-code) in plans, simulated (Mnemopyx, 2026-12-20,
//! "G-code import and simulated manufacturing"): File › Import machine
//! program reads a printer's or a laser's G-code into the active plan;
//! its plan's manufacturing view in 3D plays it back over the plan's
//! parts, a timeline under it (play, step by layer, scrub) and the
//! program's lines beside it, the current one marked.
//!
//! The model keeps only the program's source (`model.MachineProgram`);
//! its moves and their times are derived here, read and timed off the
//! drawing thread (`layout.gcode`) and kept while its bytes and dialect
//! stay the same. Where the playhead is belongs to the view, as its
//! camera does: nothing about playback is a mode.

const std = @import("std");
const i18n = @import("i18n.zig");
const dvui = @import("dvui");
const redraw = @import("redraw.zig");
const layout = @import("graven_layout");
const platform = @import("graven_platform");
const app = @import("main.zig");
const doc = @import("doc.zig");
const files = @import("files.zig");
const display = @import("display.zig");
const docviews = @import("graven_ui").views;
const camera3d = @import("view3d/camera3d.zig");
const canvas_grids = @import("canvas/grids.zig");
const manufacture_view = @import("manufacture_view.zig");
const mesh_jobs = @import("view3d/mesh_jobs.zig");
const ribbon_tiles = @import("ribbon_tiles.zig");
const ui = @import("graven_ui");
const words = @import("words.zig");
const look = @import("program_look.zig");
const compared = @import("program_compare.zig");
const beds = @import("beds.zig");
const beads3d = @import("view3d/beads.zig");
const props3d = @import("view3d/props.zig");
const shade3d = @import("view3d/shade3d.zig");
const occt3d = @import("graven_occt3d");
const faces = @import("view3d/faces.zig");
const gcode = layout.gcode;
const geom = layout.geom;
const ObjectId = layout.model.ObjectId;
const refId = layout.model.refId;
const jobs = @import("graven_jobs");
const off_thread = @import("off_thread.zig");

// Derived: read and timed off the drawing thread ---------------------------

/// A program read: its moves and their times, or why it could not be.
pub const Read = struct {
    program: ?gcode.Program = null,
    /// Each move's end, seconds from the start.
    ends: []const f64 = &.{},
    /// The source text and where each of its lines starts.
    text: []const u8 = "",
    line_starts: []const u32 = &.{},
    /// What it lays, as solids, and how long that takes.
    beads: beads3d.Beads = .{},
    measures: gcode.measures.Measures = .{},
    message: []const u8 = "",
    /// How long reading and timing took, ms.
    ms: f64 = 0,

    pub fn total(r: *const Read) f64 {
        return if (r.ends.len > 0) r.ends[r.ends.len - 1] else 0;
    }

    /// Source line `n` (from 1), without its line end.
    pub fn lineText(r: *const Read, n: u32) []const u8 {
        if (n == 0 or n > r.line_starts.len) return "";
        const s = r.line_starts[n - 1];
        const e = if (n < r.line_starts.len) r.line_starts[n] else @as(u32, @intCast(r.text.len));
        return std.mem.trimEnd(u8, r.text[s..e], "\r\n");
    }
};

/// A program read and timed, a job on a lane (`lib/jobs`).
const Reading = struct {
    /// Its own copy of the file.
    data: []const u8,
    dialect: gcode.Dialect,
    gpa: std.mem.Allocator,

    pub const name = "machine program";
    pub const order: jobs.Order = .all;
    pub const Result = struct { arena: std.heap.ArenaAllocator, read: Read };

    pub fn run(w: *Reading, t: *jobs.Task) !Result {
        const from = platform.monotonicNs();
        var arena: std.heap.ArenaAllocator = .init(w.gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        try t.at("reading G-code");
        var diag: gcode.Diag = .{};
        var mb: [256]u8 = undefined;
        var r: Read = w.readNow(a, t, &diag) catch |err| switch (err) {
            error.Canceled => |e| return e,
            error.OutOfMemory => .{ .message = "Out of memory reading it." },
            error.Unsupported => .{ .message = a.dupe(u8, diag.message(&mb)) catch "" },
        };
        r.ms = @as(f64, @floatFromInt(platform.monotonicNs() - from)) / 1e6;
        return .{ .arena = arena, .read = r };
    }

    fn readNow(w: *Reading, a: std.mem.Allocator, t: *jobs.Task, diag: *gcode.Diag) gcode.Error!Read {
        const stop: gcode.Stop = .{ .ctx = t, .asked = jobs.Task.hook };
        const text = try a.dupe(u8, try gcode.source(a, w.data, diag));
        const p = try gcode.read(a, text, .{ .dialect = w.dialect, .stop = stop }, diag);
        const ends = try gcode.plan.times(a, p, stop);
        var starts: std.ArrayList(u32) = .empty;
        try starts.append(a, 0);
        for (text, 0..) |c, k| if (c == '\n' and k + 1 < text.len) try starts.append(a, @intCast(k + 1));
        const laid = try beads3d.Beads.of(a, p, stop);
        return .{ .program = p, .ends = ends, .text = text, .line_starts = starts.items, .beads = laid, .measures = try .of(a, p, ends, stop) };
    }

    pub fn deinit(w: *Reading) void {
        w.gpa.free(w.data);
    }

    pub fn drop(r: *Result) void {
        r.arena.deinit();
    }
};

const Lane = jobs.Lane(Reading);
var lane: ?Lane = null;

/// A program of the document's: being read, or read.
const Entry = struct {
    id: ObjectId,
    key: u64,
    ticket: Lane.Ticket,
    got: ?Reading.Result = null,
};

/// (Each stays where it is: what is read is handed out by its address.)
var entries: std.ArrayList(*Entry) = .empty;

fn keyOf(mp: layout.model.MachineProgram) u64 {
    return std.hash.Wyhash.hash(@backingInt(mp.dialect), mp.data);
}

/// What has been read since, to its program; a program no longer waited for
/// is let go.
fn collect() void {
    const l = if (lane) |*l| l else return;
    while (l.take()) |d| {
        var r = d.result catch continue;
        for (entries.items) |e| {
            if (e.ticket != d.ticket) continue;
            e.got = r;
            break;
        } else Reading.drop(&r);
    }
}

fn forget(k: usize) void {
    const e = entries.swapRemove(k);
    if (e.got) |*r| Reading.drop(r);
    doc.state.gpa.destroy(e);
}

/// Program `i`'s moves and times once read (reading starts the first
/// time it is asked for, and again when its bytes or dialect change);
/// null while being read.
pub fn derived(i: usize) ?*const Read {
    const m = &doc.state.model;
    if (i >= m.machine_programs.items.len) return null;
    const mp = m.machine_programs.items[i].*;
    const key = keyOf(mp);
    collect();
    var k: usize = 0;
    while (k < entries.items.len) {
        const e = entries.items[k];
        if (e.id == mp.id and e.key == key) return if (e.got) |*r| &r.read else null;
        // Superseded (another file, another dialect).
        if (e.id == mp.id) forget(k) else k += 1;
    }
    startReading(mp, key) catch |err| std.log.warn("machine program not read: {s}", .{@errorName(err)});
    return null;
}

fn startReading(mp: layout.model.MachineProgram, key: u64) !void {
    const gpa = doc.state.gpa;
    if (lane == null) lane = .init(off_thread.host());
    try entries.ensureUnusedCapacity(gpa, 1);
    const e = try gpa.create(Entry);
    errdefer gpa.destroy(e);
    const data = try gpa.dupe(u8, mp.data);
    // (The work is the lane's, whether or not it can be posted.)
    e.* = .{ .id = mp.id, .key = key, .ticket = try lane.?.post(.{ .data = data, .dialect = mp.dialect, .gpa = gpa }) };
    entries.appendAssumeCapacity(e);
}

/// Whether program `i` is being read now.
pub fn reading(i: usize) bool {
    const m = &doc.state.model;
    if (i >= m.machine_programs.items.len) return false;
    const mp = m.machine_programs.items[i].*;
    collect();
    for (entries.items) |e| if (e.id == mp.id and e.got == null) return true;
    return false;
}

/// At the end, before the host it works on.
pub fn deinit() void {
    if (lane) |*l| l.deinit();
    lane = null;
    while (entries.items.len > 0) forget(entries.items.len - 1);
    entries.deinit(doc.state.gpa);
    entries = .empty;
    look.deinit();
    compared.deinit();
}

// Import ----------------------------------------------------------------------

/// File › Import machine program: the G-code at `path` read (a command
/// its dialect does not know refuses it, saying where), added to the
/// active plan (a new plan when there is none), centred on its parts,
/// and shown in the plan's 3D view.
pub fn importProgram(path: []const u8) void {
    files.read(Import, path, .{});
}

const Import = struct {
    pub const Got = struct { bytes: []const u8, dialect: gcode.Dialect, bounds: [2][3]f32 };

    pub fn read(_: *Import, j: *files.Job) !Got {
        const bytes = try j.bytes(1 << 30);
        try j.t.at("reading G-code");
        var diag: gcode.Diag = .{};
        const why = try j.a.alloc(u8, 256);
        const text = gcode.source(j.a, bytes, &diag) catch return j.refuse(diag.message(why[0..256]));
        const dialect = gcode.detect(text);
        const p = gcode.read(j.a, text, .{ .dialect = dialect, .stop = .{ .ctx = j.t, .asked = jobs.Task.hook } }, &diag) catch |err| switch (err) {
            error.Unsupported => return j.refuse(diag.message(why[0..256])),
            else => |e| return e,
        };
        return .{ .bytes = bytes, .dialect = dialect, .bounds = p.bounds() };
    }

    pub fn give(_: *Import, j: *files.Job, got: Got) void {
        const m = &doc.state.model;
        var plan_id = refId(m.active_plan);
        if (m.planIndex(plan_id) == null) {
            if (m.plans.items.len > 0) {
                plan_id = m.plans.items[0].id;
            } else if (manufacture_view.makePlan(null, if (got.dialect.additive()) .fdm else .laser_cut) catch null) |id| {
                // (Its panels', made as the program makes them.)
                plan_id = id;
            } else {
                var nb: [32]u8 = undefined;
                const name = j.a.dupe(u8, m.freshName(&nb, .plans, "Plan")) catch "Plan1";
                plan_id = app.act(.addPlan, .{.{ .name = name }}) catch return app.tell("No plan could be made for it. ");
            }
        }
        var base = j.base();
        for ([_][]const u8{ ".gcode.3mf", ".gcode", ".gco", ".nc", ".gc", ".g", ".3mf" }) |ext| {
            if (base.len > ext.len and std.ascii.endsWithIgnoreCase(base, ext)) {
                base = base[0 .. base.len - ext.len];
                break;
            }
        }
        var nbuf: [64]u8 = undefined;
        const i = app.act(.addMachineProgram, .{ identifier(&nbuf, base), j.path, got.bytes, got.dialect, plan_id }) catch return app.tell("That program could not be added. ");
        centreOnParts(i, got.bounds);
        doc.state.context = .{ .machine_program = i };
        showIn3d(plan_id);
        app.tell("Machine program imported into the plan, shown in its 3D view: the timeline under it plays it back. ");
    }
};

/// `s` as an auto-generated name may be (Mnemopyx, 2026-12-17: letters,
/// digits and underscores, not starting with a digit).
fn identifier(buf: []u8, s: []const u8) []const u8 {
    var n: usize = 0;
    if (s.len == 0 or std.ascii.isDigit(s[0])) {
        @memcpy(buf[0..7], "Program");
        n = 7;
    }
    for (s) |c| {
        if (n == buf.len) break;
        buf[n] = if (std.ascii.isAlphanumeric(c)) c else '_';
        n += 1;
    }
    return buf[0..n];
}

fn showIn3d(plan_id: ObjectId) void {
    manufacture_view.showManufactureView(plan_id);
    manufacture_view.setSolid(app.vl.active, true);
}

/// Program `i`'s origin set so what it makes (within `pb`, its own
/// coordinates) sits on the part it most
/// likely makes: of its plan's parts as built in 3D, the one whose
/// footprint is closest in size to the program's, its bottom on that
/// part's (a slicer centres on its own bed, which is not where Graven
/// laid the parts out); a laser's on its top, where it burns. Until the plan's parts are built, it waits
/// (`centre_pending`) and is done then.
fn centreOnParts(i: usize, pb: [2][3]f32) void {
    const m = &doc.state.model;
    var mp = m.machine_programs.items[i].*;
    const plan_id = refId(mp.plan);
    const pi = m.planIndex(plan_id) orelse return;
    const slot = mesh_jobs.sourceMesh(.{ .plan = plan_id }, m.plans.items[pi].tolerance) orelse {
        centre_pending = mp.id;
        return;
    };
    if (slot.failed != null) return;
    const ms = slot.mesh;
    const pw = pb[1][0] - pb[0][0];
    const ph = pb[1][1] - pb[0][1];
    var best: ?[2][3]f64 = null;
    var best_d = std.math.inf(f64);
    for (slot.owners) |o| {
        const id = switch (o.owner) {
            .panel => |x| x,
            else => continue,
        };
        // A panel's triangles may come in several runs: its whole box.
        var lo: [3]f64 = @splat(std.math.inf(f64));
        var hi: [3]f64 = @splat(-std.math.inf(f64));
        for (slot.owners) |o2| switch (o2.owner) {
            .panel => |x| if (x == id) for (ms.tris[o2.tris[0]..@min(o2.tris[1], ms.tris.len)]) |t| for (t) |vi| for (0..3) |c| {
                lo[c] = @min(lo[c], ms.pos[vi][c]);
                hi[c] = @max(hi[c], ms.pos[vi][c]);
            },
            else => {},
        };
        if (!(hi[0] >= lo[0])) continue;
        const d = @abs((hi[0] - lo[0]) - pw) + @abs((hi[1] - lo[1]) - ph);
        if (d < best_d) {
            best_d = d;
            best = .{ lo, hi };
        }
    }
    // No part built as a solid (a plan that only cuts and prints): its
    // parts' sheets, as they lie (`stockBoxes`).
    if (best == null) for (stockBoxes(plan_id)) |sb| {
        const d = @abs((sb[1][0] - sb[0][0]) - pw) + @abs((sb[1][1] - sb[0][1]) - ph);
        if (d < best_d) {
            best_d = d;
            best = sb;
        }
    };
    const b = best orelse return;
    if (platform.env("GRAVEN_PROGRAM_LOG") != null) std.debug.print("program: bounds {any}, part {any}\n", .{ pb, b });
    mp.at = .of(.{ (b[0][0] + b[1][0]) / 2 - (pb[0][0] + pb[1][0]) / 2, (b[0][1] + b[1][1]) / 2 - (pb[0][1] + pb[1][1]) / 2, if (mp.dialect.additive()) b[0][2] else b[1][2] }, layout.units.mm);
    centre_pending = null;
    app.act(.setMachineProgram, .{ mp.id, mp }) catch {};
    // Views fitted to where it was look again.
    for (&fitted, 0..) |*f, v| if (f.*) {
        f.* = false;
        camera3d.cams[v].set = false;
    };
}

/// The plan's parts as flat sheets where they lie, mm, `.{lo, hi}`.
fn stockBoxes(plan_id: ObjectId) []const [2][3]f64 {
    const m = &doc.state.model;
    const pi = m.planIndex(plan_id) orelse return &.{};
    const ar = dvui.currentWindow().arena();
    var out: std.ArrayList([2][3]f64) = .empty;
    const on = beds.of(m.plans.items[pi].*);
    for (app.mfgGeometry(m.plans.items[pi].*)) |pt| {
        const b = beds.boxOf(on, pt.panel);
        out.append(ar, .{ .{ b.x0, b.y0, 0 }, .{ b.x1, b.y1, 0 } }) catch break;
    }
    return out.items;
}

/// A program waiting for its plan's parts to be built to be centred on
/// them (`centreOnParts`).
var centre_pending: ?ObjectId = null;

/// Centres the program waiting for its parts, once they are built.
fn centreWhenBuilt() void {
    const id = centre_pending orelse return;
    const m = &doc.state.model;
    const i = m.machineProgramIndex(id) orelse {
        centre_pending = null;
        return;
    };
    const r = derived(i) orelse return;
    centreOnParts(i, (r.program orelse return).bounds());
}

// Playback, per view ----------------------------------------------------------

const speeds = [_]f64{ 1, 5, 20, 50, 100, 200, 500, 1000 };

pub const Play = struct {
    /// Seconds into the program shown; null: the whole of it made.
    t: ?f64 = null,
    playing: bool = false,
    speed: u8 = 4,
    last_ns: i128 = 0,
};

pub var plays: [docviews.max_views]Play = @splat(.{});
/// Views fitted to their programs (when the plan has nothing built).
pub var fitted: [docviews.max_views]bool = @splat(false);

/// The last of plan `plan_id`'s programs (the one its view plays).
pub fn programOfPlan(plan_id: ObjectId) ?usize {
    const all = doc.state.model.machine_programs.items;
    var k = all.len;
    while (k > 0) {
        k -= 1;
        if (refId(all[k].plan) == plan_id) return k;
    }
    return null;
}

/// What a slicer run from here made (`slicing.zig`), its origin in the plan.
pub const Sliced = struct { bytes: []const u8, dialect: gcode.Dialect, at: geom.Point };

/// `s` as plan `plan_id`'s program, in place of the one sliced before (it
/// has no file of its own), and shown in the plan's 3D view.
pub fn takeSliced(plan_id: ObjectId, s: Sliced) !void {
    const m = &doc.state.model;
    const plan = m.plans.items[m.planIndex(plan_id) orelse return error.NoPlan].*;
    const key = app.mergeKey(.{ "sliced", plan_id, m.revision });
    const i = for (m.machine_programs.items, 0..) |mp, k| {
        if (refId(mp.plan) == plan_id and mp.path.len == 0) break k;
    } else new: {
        var nb: [64]u8 = undefined;
        var nbuf: [64]u8 = undefined;
        const name = std.fmt.bufPrint(&nb, "{s} sliced", .{plan.name[0..@min(plan.name.len, 40)]}) catch "Sliced";
        break :new try app.actM(key, .addMachineProgram, .{ identifier(&nbuf, name), "", s.bytes, s.dialect, plan_id });
    };
    var mp = m.machine_programs.items[i].*;
    mp.data = s.bytes;
    mp.sha256 = "";
    mp.dialect = s.dialect;
    mp.at = .of(.{ s.at.x, s.at.y, 0 }, layout.units.mm);
    try app.actM(key, .setMachineProgram, .{ mp.id, mp });
    if (centre_pending == mp.id) centre_pending = null;
    showIn3d(plan_id);
}

/// The bounds of plan `plan_id`'s programs where they sit, mm.
pub fn bounds(plan_id: ObjectId) ?[2][3]f64 {
    const m = &doc.state.model;
    var lo: [3]f64 = @splat(std.math.inf(f64));
    var hi: [3]f64 = @splat(-std.math.inf(f64));
    var any = false;
    for (m.machine_programs.items, 0..) |mp, k| {
        if (refId(mp.plan) != plan_id) continue;
        const r = derived(k) orelse continue;
        const p = r.program orelse continue;
        const b = p.bounds();
        const at = mp.at.in(layout.units.mm);
        for (0..3) |c| {
            lo[c] = @min(lo[c], b[0][c] + at[c]);
            hi[c] = @max(hi[c], b[1][c] + at[c]);
        }
        any = true;
    }
    return if (any) .{ lo, hi } else null;
}

/// What plan `plan_id`'s program has made by view `v`'s playhead, for the
/// view to draw with the plan's parts; null while there is none.
pub fn made(v: u8, plan_id: ObjectId) ?beads3d.Shown {
    centreWhenBuilt();
    const i = programOfPlan(plan_id) orelse return null;
    const r = derived(i) orelse return null;
    const p = r.program orelse return null;
    if (p.count() == 0) return null;
    const mp = doc.state.model.machine_programs.items[i].*;
    advance(v, r);
    const where = under(v, r);
    const col = look.colours(v, r) orelse return null;
    var at = mp.at.in(layout.units.mm);
    // (A burn is seen on the face it is in, not under it.)
    if (!p.dialect.additive()) at[2] += 0.03;
    const bead = r.beads.before[where.move];
    return .{
        .id = std.hash.Wyhash.hash(v, std.mem.asBytes(&keyOf(mp))),
        .beads = &r.beads,
        .colours = col.colours,
        .colour_key = col.key,
        .from = if (look.looks[v].one_layer) firstOfLayer(p, r, p.layer[where.move]) else 0,
        // (A move that lays nothing: what is before it, whole.)
        .last = if (bead < r.beads.move.len and r.beads.move[bead] == where.move) bead else bead -| 1,
        .along = if (bead < r.beads.move.len and r.beads.move[bead] == where.move) @floatCast(where.along) else 1,
        .at = at,
    };
}

/// The move under view `v`'s playhead, and how far along it is.
fn under(v: u8, r: *const Read) gcode.plan.At {
    return if (plays[v].t) |t| gcode.plan.at(r.ends, t) else .{ .move = r.program.?.count() - 1, .along = 1 };
}

/// The first bead laid on layer `l`.
fn firstOfLayer(p: gcode.Program, r: *const Read, l: u32) u32 {
    const k = std.mem.indexOfScalar(u32, p.layer, l) orelse return 0;
    return r.beads.before[k];
}

/// The triangles of `owners` that are the parts plan `plan_id`'s program
/// prints: those standing where it lays its beads, which hide them. How
/// they are seen through is the view's (`look`).
pub fn ghosts(v: u8, plan_id: ObjectId, ms: occt3d.Mesh, owners: []const faces.Owned) shade3d.Ghosts {
    const i = programOfPlan(plan_id) orelse return .{};
    const r = derived(i) orelse return .{};
    const p = r.program orelse return .{};
    if (!p.dialect.additive()) return .{};
    const b = p.bounds();
    const at = doc.state.model.machine_programs.items[i].at.in(layout.units.mm);
    var runs: std.ArrayList([2]usize) = .empty;
    for (owners) |o| {
        if (o.owner == .plane) continue;
        var mid: [2]f64 = .{ 0, 0 };
        var n: f64 = 0;
        for (ms.tris[o.tris[0]..@min(o.tris[1], ms.tris.len)]) |t| for (t) |vi| {
            for (0..2) |c| mid[c] += ms.pos[vi][c];
            n += 1;
        };
        if (n == 0) continue;
        const inside = for (0..2) |c| {
            const x = mid[c] / n - at[c];
            if (x < b[0][c] or x > b[1][c]) break false;
        } else true;
        if (inside) runs.append(dvui.currentWindow().arena(), o.tris) catch break;
    }
    return .{ .runs = runs.items, .alpha = switch (look.looks[v].design) {
        .hidden, .differences => 0,
        .through => 90,
    } };
}

/// Where what plan `plan_id`'s program prints differs from the parts it is
/// of (`g`, of `ms`), up to view `v`'s playhead, when the view shows that.
pub fn differences(v: u8, plan_id: ObjectId, ms: occt3d.Mesh, g: shade3d.Ghosts) ?beads3d.Shown {
    if (look.looks[v].design != .differences or g.runs.len == 0) return null;
    const i = programOfPlan(plan_id) orelse return null;
    const r = derived(i) orelse return null;
    const p = r.program orelse return null;
    if (centre_pending != null) return null;
    const mp = doc.state.model.machine_programs.items[i].*;
    const at = mp.at.in(layout.units.mm);
    compared.ask(v, keyOf(mp), p, at, ms, g.runs);
    return compared.shown(v, p.layer[under(v, r).move], look.looks[v].one_layer, at);
}

/// The bed plan `plan_id`'s program was made for, where its own origin puts
/// it: as the program says it is, else its machine's in the plan, from its
/// origin; null when what it makes is not on that.
pub fn bedOf(plan_id: ObjectId) ?geom.Box {
    const m = &doc.state.model;
    const i = programOfPlan(plan_id) orelse return null;
    const p = (derived(i) orelse return null).program orelse return null;
    const at = m.machine_programs.items[i].at.in(layout.units.mm);
    const said: gcode.Bed = p.bed orelse for (m.plans.items[m.planIndex(plan_id) orelse return null].operations) |op| {
        const pr = m.profileById(refId(op.process)) orelse continue;
        if ((pr.kind() == .fdm) != p.dialect.additive()) continue;
        const size = beds.sizeOf(pr.params) orelse continue;
        break .{ .lo = .{ 0, 0 }, .hi = .{ @floatCast(size.w), @floatCast(size.d) } };
    } else return null;
    const b = p.bounds();
    for (0..2) |k| if (b[0][k] < said.lo[k] - 0.5 or b[1][k] > said.hi[k] + 0.5) return null;
    return .{ .x0 = at[0] + said.lo[0], .y0 = at[1] + said.lo[1], .x1 = at[0] + said.hi[0], .y1 = at[1] + said.hi[1] };
}

/// The sheets plan `plan_id`'s parts are cut from, where nothing of it is
/// built as a solid, under what its program does.
pub fn addStock(props: *props3d.Props, plan_id: ObjectId) void {
    if (programOfPlan(plan_id) == null) return;
    for (stockBoxes(plan_id)) |b| {
        const birch: dvui.Color = .{ .r = 0xd8, .g = 0xbc, .b = 0x8e };
        props.quad(.{ .{ b[0][0], b[0][1], 0 }, .{ b[1][0], b[0][1], 0 }, .{ b[1][0], b[1][1], 0 }, .{ b[0][0], b[1][1], 0 } }, birch) catch return;
    }
}

/// Plan `plan_id`'s program's head in view `v`, where the playhead is,
/// while playing or paused partway.
pub fn drawHead(v: u8, area: dvui.Rect.Physical, c: camera3d.Cam3d, plan_id: ObjectId) void {
    if (plays[v].t == null) return;
    const i = programOfPlan(plan_id) orelse return;
    const r = derived(i) orelse return;
    const p = r.program orelse return;
    const at = doc.state.model.machine_programs.items[i].at.in(layout.units.mm);
    const where = under(v, r);
    const mk = where.move;
    const ax = camera3d.camAxes(c);
    const px = dvui.windowNaturalScale();
    const Place = struct {
        area: dvui.Rect.Physical,
        c: camera3d.Cam3d,
        ax: [3][3]f64,
        at: [3]f64,
        fn of(s: @This(), q: [3]f32) dvui.Point.Physical {
            return beads3d.screen(.{ q[0] + s.at[0], q[1] + s.at[1], q[2] + s.at[2] }, s.area, s.c, s.ax);
        }
    };
    const to: Place = .{ .area = area, .c = c, .ax = ax, .at = at };
    var hp = p.pos[mk + 1];
    const f: f32 = @floatCast(where.along);
    for (0..3) |a| hp[a] = p.pos[mk][a] + (p.pos[mk + 1][a] - p.pos[mk][a]) * f;
    const h = to.of(hp);
    // A travel under way: the line it is going along.
    if (p.kind[mk] == .travel)
        dvui.Path.stroke(.{ .points = &.{ to.of(p.pos[mk]), to.of(p.pos[mk + 1]) } }, .{ .thickness = 1.5 * px, .color = .{ .color = .{ .r = 0x3c, .g = 0x8c, .b = 0xff, .a = 200 } } });
    if (!p.dialect.additive()) {
        const red: dvui.Color = .{ .r = 0xff, .g = 0x30, .b = 0x30 };
        dvui.Path.stroke(.{ .points = &.{ .{ .x = h.x - 9 * px, .y = h.y }, .{ .x = h.x + 9 * px, .y = h.y } } }, .{ .thickness = 1.5 * px, .color = .{ .color = red } });
        dvui.Path.stroke(.{ .points = &.{ .{ .x = h.x, .y = h.y - 9 * px }, .{ .x = h.x, .y = h.y + 9 * px } } }, .{ .thickness = 1.5 * px, .color = .{ .color = red } });
        return;
    }
    // A nozzle: a cone above the point it lays at.
    const up = to.of(.{ hp[0], hp[1], hp[2] + 6 });
    const ux = up.x - h.x;
    const uy = up.y - h.y;
    const ul = @max(1, @sqrt(ux * ux + uy * uy));
    const cone = @max(14 * px, ul);
    const tx = ux / ul * cone;
    const ty = uy / ul * cone;
    const wx = -ty * 0.45;
    const wy = tx * 0.45;
    var tb = dvui.Triangles.Builder.init(dvui.currentWindow().arena(), 3, 3) catch return;
    const nz: dvui.Color.PMA = .fromColor(.{ .r = 0xc8, .g = 0x9b, .b = 0x3c, .a = 235 });
    tb.appendVertex(.{ .pos = h, .col = nz });
    tb.appendVertex(.{ .pos = .{ .x = h.x + tx + wx, .y = h.y + ty + wy }, .col = nz });
    tb.appendVertex(.{ .pos = .{ .x = h.x + tx - wx, .y = h.y + ty - wy }, .col = nz });
    tb.appendTriangles(&.{ 0, 1, 2 });
    dvui.renderTriangles(tb.build_unowned(), null) catch {};
}

/// The playhead moved on by the time since the last frame, at the
/// view's speed; stops at the end.
fn advance(v: u8, r: *const Read) void {
    const play = &plays[v];
    const now = platform.monotonicNs();
    defer play.last_ns = now;
    if (!play.playing) return;
    const dt = @as(f64, @floatFromInt(now - play.last_ns)) / 1e9;
    var t = (play.t orelse 0) + @min(dt, 0.25) * speeds[play.speed];
    if (t >= r.total()) {
        t = r.total();
        play.playing = false;
    }
    play.t = t;
    redraw.ask();
}

pub fn clock(buf: []u8, secs: f64) []const u8 {
    const s: u64 = @intFromFloat(@max(0, secs));
    return if (s >= 3600)
        std.fmt.bufPrint(buf, "{d}:{d:0>2}:{d:0>2}", .{ s / 3600, (s / 60) % 60, s % 60 }) catch ""
    else
        std.fmt.bufPrint(buf, "{d}:{d:0>2}", .{ s / 60, s % 60 }) catch "";
}

const bar_height: f32 = 40;
const lines_width: f32 = 360;

/// The bottom panes over the views, and the timeline above them, natural.
fn foot() f32 {
    return app.overlayInsets().bottom + bar_height;
}

/// Whether a view `width` (natural) wide has room for a program's lines
/// beside what it makes.
fn linesFit(width: f32) bool {
    return width >= 2.4 * lines_width;
}

/// What of a 3D view's `area` plan `plan_id`'s timeline and lines leave.
pub fn clearOf(plan_id: ObjectId, area: dvui.Rect.Physical) dvui.Rect.Physical {
    if (programOfPlan(plan_id) == null) return area;
    const ns = dvui.windowNaturalScale();
    var r = area;
    r.h = @max(1, r.h - foot() * ns);
    if (linesFit(area.w / ns)) r.w -= lines_width * ns;
    if (look.keyFits(area.w / ns)) {
        r.x += look.key_width * ns;
        r.w -= look.key_width * ns;
    }
    return r;
}

/// Whether point `p` of 3D view `v` of plan `plan_id` is its scene's: not
/// its timeline's, its lines' or its key's.
pub fn free(v: u8, plan_id: ObjectId, area: dvui.Rect.Physical, p: dvui.Point.Physical) bool {
    if (programOfPlan(plan_id) == null) return true;
    return clearOf(plan_id, area).contains(p) and !look.covers(v, p);
}

/// The timeline under 3D view `v` of plan `plan_id`, and, where the view
/// is wide enough, the program's lines at its right.
pub fn timeline(v: u8, plan_id: ObjectId) void {
    const i = programOfPlan(plan_id) orelse return;
    const mp = doc.state.model.machine_programs.items[i].*;
    const r = derived(i) orelse {
        var tl = dvui.textLayout(@src(), .{}, .{ .background = true, .gravity_x = 0.5, .gravity_y = 0, .margin = .all(8), .padding = .all(6), .id_extra = v });
        tl.addText(i18n.text("Reading the machine program…"), .{});
        tl.deinit();
        return;
    };
    const p = r.program orelse return;
    const play = &plays[v];
    const total = r.total();
    const t = play.t orelse total;
    const saved_group = app.pushGroup("program");
    defer app.popGroup(saved_group);
    const where = gcode.plan.at(r.ends, t);
    const line = p.line[where.move];
    const room = dvui.parentGet().data().contentRect().justSize();
    const lines = linesFit(room.w);
    look.clear(v);
    look.drawKey(v, r);
    if (look.layerSlider(v, p, p.layer[where.move], if (lines) room.w - lines_width else room.w, room.h - foot())) |l| {
        play.t = r.ends[lastOfLayer(p, l)];
        play.playing = false;
    }
    {
        var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .rect = .{ .x = 0, .y = room.h - foot(), .w = room.w, .h = bar_height }, .background = true, .color_fill = .{ .color = app.colors.desk }, .padding = .{ .x = 12, .y = 4, .w = 12, .h = 4 }, .id_extra = v });
        defer bar.deinit();
        var frac: f32 = if (total > 0) @floatCast(t / total) else 1;
        if (dvui.slider(@src(), .{ .fraction = &frac }, .{ .expand = .horizontal, .gravity_y = 0.5, .min_size_content = .{ .w = 80, .h = 18 }, .tag = "program.timeline", .id_extra = v })) {
            play.t = @as(f64, frac) * total;
            play.playing = false;
        }
        var cb: [16]u8 = undefined;
        var cb2: [16]u8 = undefined;
        var lb: [128]u8 = undefined;
        const layer_text: []const u8 = if (p.layers.len > 0)
            (std.fmt.bufPrint(&lb, "{s} / {s} · layer {d} of {d}, z {d:.2} mm", .{ clock(&cb, t), clock(&cb2, total), p.layer[where.move] + 1, p.layers.len, p.pos[where.move + 1][2] }) catch "")
        else
            (std.fmt.bufPrint(&lb, "{s} / {s}", .{ clock(&cb, t), clock(&cb2, total) }) catch "");
        dvui.labelNoFmt(@src(), layer_text, .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 8 }, .min_size_content = .{ .w = 270 }, .id_extra = 2 });
    }
    // Its lines round the current one, the current marked.
    if (lines) {
        const height = room.h - foot();
        const shown_lines: u32 = @intFromFloat(@max(3, (height - 48) / dvui.themeGet().font_mono.textSize("0").h - 1));
        var pane = dvui.box(@src(), .{ .dir = .vertical }, .{ .rect = .{ .x = room.w - lines_width, .y = 0, .w = lines_width, .h = height }, .background = true, .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) }, .padding = .all(8), .id_extra = v + 50 });
        defer pane.deinit();
        words.label(@src(), "{s} · line {d} of {d}", .{ mp.name, line, p.lines }, .{ .font = dvui.themeGet().font_heading, .id_extra = 1 });
        const before: u32 = shown_lines / 2;
        const first = if (line > before) line - before else 1;
        var n: u32 = first;
        while (n < first + shown_lines and n <= p.lines) : (n += 1) {
            const text = r.lineText(n);
            var lb: [72]u8 = undefined;
            const shown = std.fmt.bufPrint(&lb, "{d: >6}  {s}", .{ n, text[0..@min(text.len, 40)] }) catch "";
            const current = n == line;
            if (dvui.labelClick(@src(), "{s}", .{shown}, .{}, .{ .expand = .horizontal, .gravity_x = 0, .margin = .{}, .padding = .{ .x = 2, .w = 2 }, .background = current, .color_fill = if (current) .{ .color = app.colors.accent.opacity(0.35) } else null, .font = dvui.themeGet().font_mono, .id_extra = n })) {
                // To the line's first move made.
                if (p.moveAtLine(n)) |mk| {
                    play.t = r.ends[mk];
                    play.playing = false;
                }
            }
        }
    }
}

/// The last move on layer `l`.
fn lastOfLayer(p: gcode.Program, l: u32) usize {
    return std.mem.lastIndexOfScalar(u32, p.layer, l) orelse p.count() - 1;
}

/// The time at the end of the layer `step` away from the one under `t`.
fn layerEnd(p: gcode.Program, ends: []const f64, t: f64, step: i32) f64 {
    if (p.layers.len == 0 or ends.len == 0) return if (step < 0) 0 else ends[ends.len - 1];
    const here = p.layer[gcode.plan.at(ends, t).move];
    const want_i: i64 = @as(i64, here) + step;
    if (want_i < 0) return 0;
    const want: u32 = @intCast(@min(want_i, @as(i64, @intCast(p.layers.len - 1))));
    // The last move on that layer.
    var last: ?usize = null;
    for (p.layer, 0..) |l, k| {
        if (l == want) last = k;
        if (l > want) break;
    }
    return if (last) |k| ends[k] else ends[ends.len - 1];
}

// Properties ------------------------------------------------------------------

pub fn properties(i: usize) void {
    const m = &doc.state.model;
    if (i >= m.machine_programs.items.len) return;
    const saved_group = app.pushGroup("program");
    defer app.popGroup(saved_group);
    const mp = m.machine_programs.items[i].*;
    var next = mp;
    var changed = false;
    if (app.textProp("Name", mp.name, 1)) |v| {
        next.name = v;
        changed = true;
    }
    app.propText("File", "{s}", .{if (mp.path.len > 0) mp.path else i18n.text("none: sliced from its plan")}, 2);
    {
        const names = [_][]const u8{ gcode.Dialect.marlin.label(), gcode.Dialect.klipper.label(), gcode.Dialect.grbl.label(), gcode.Dialect.bambu.label() };
        if (app.choiceRow("Dialect", &names, @backingInt(mp.dialect), 3)) |k| {
            next.dialect = @fromBackingInt(@intCast(k));
            changed = true;
        }
    }
    if (derived(i)) |r| {
        if (r.program) |p| {
            var counts: [5]usize = @splat(0);
            for (p.kind) |k| counts[@backingInt(k)] += 1;
            app.propText("Read as", "{s}{s}{s}", .{ p.dialect.label(), if (p.producer.len > 0) ", from " else "", p.producer[0..@min(p.producer.len, 40)] }, 4);
            if (p.dialect.additive())
                app.propText("Moves", "{d}: {d} extruding, {d} travels, {d} retracts", .{ p.count(), counts[@backingInt(gcode.Kind.extrude)], counts[@backingInt(gcode.Kind.travel)], counts[@backingInt(gcode.Kind.retract)] }, 5)
            else
                app.propText("Moves", "{d}: {d} burning, {d} travels", .{ p.count(), counts[@backingInt(gcode.Kind.burn)], counts[@backingInt(gcode.Kind.travel)] }, 5);
            if (p.layers.len > 0) app.propText("Layers", "{d}, up to {d:.2} mm", .{ p.layers.len, p.layers[p.layers.len - 1] }, 6);
            var cb: [16]u8 = undefined;
            app.propText("Time, Graven's plan", "{s}", .{clock(&cb, r.total())}, 7);
            if (p.slicer_seconds) |s| {
                var cb2: [16]u8 = undefined;
                app.propText("Time, the slicer's", "{s} ({d:.1} % apart)", .{ clock(&cb2, s), 100 * (r.total() - s) / s }, 8);
            }
        } else app.propText("Read as", "not read: {s}", .{r.message}, 4);
    } else app.propText("Read as", "reading…", .{}, 4);
    app.heading("Where it sits", .{}, 9);
    const labels = [_][]const u8{ "Origin x, mm", "Origin y, mm", "Origin z, mm" };
    var at = mp.at.in(layout.units.mm);
    for (labels, 0..) |lab, k| if (canvas_grids.numberProp(lab, at[k], -10000, 10000, 10 + k)) |val| {
        at[k] = val;
        next.at = .of(at, layout.units.mm);
        changed = true;
    };
    app.endSection();
    if (changed) app.actM(app.mergeKey(.{ "machine program", mp.id }), .setMachineProgram, .{ mp.id, next }) catch app.tell("That name is taken or cannot be used. ");
    app.keyButton(@src(), "centre-on-the-parts", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    app.keyButton(@src(), "show-in-3d", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    app.keyButton(@src(), "remove", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

fn contextProgram() ?usize {
    return switch (doc.state.context) {
        .machine_program => |i| if (i < doc.state.model.machine_programs.items.len) i else null,
        else => null,
    };
}

/// The program view `v` plays (by the button's `arg`).
fn viewRead(arg: i32) ?struct { play: *Play, read: *const Read, program: gcode.Program } {
    const v = viewOf(arg) orelse return null;
    const id: ObjectId = @fromBackingInt(@intCast(app.vl.views[v].target));
    const i = programOfPlan(id) orelse return null;
    const r = derived(i) orelse return null;
    return .{ .play = &plays[v], .read = r, .program = r.program orelse return null };
}

/// The view a playback key acts in: its own (`arg`), or the active one
/// (-1, the ribbon's keys).
fn viewOf(arg: i32) ?u8 {
    if (arg < 0) return app.vl.active;
    if (arg >= docviews.max_views) return null;
    return @intCast(arg);
}

/// The playback tiles' states (ribbon_tiles.zig): shown while the active
/// view's plan holds a program; Play lit and a pause sign while playing;
/// Speed says the speed now.
pub const states = std.StaticStringMap(ribbon_tiles.StateFn).initComptime(.{
    .{ "program.to-start", shownWithProgram },
    .{ "program.layer-back", layered },
    .{ "program.layer-on", layered },
    .{ "program.to-end", shownWithProgram },
    .{ "program.play", struct {
        fn f(_: *const ui.Tile) ribbon_tiles.State {
            const x = viewRead(-1) orelse return .{ .shown = programOfPlan(activePlan() orelse return .{ .shown = false }) != null, .applies = false };
            return if (x.play.playing) .{ .on = true, .icon = dvui.entypo.controller_pause } else .{};
        }
    }.f },
    .{ "program.speed", struct {
        fn f(_: *const ui.Tile) ribbon_tiles.State {
            var st = shownWithProgram(undefined);
            if (!st.shown) return st;
            const static = struct {
                var buf: [24]u8 = undefined;
            };
            st.detail = std.fmt.bufPrint(&static.buf, "Now: {d}×", .{speeds[plays[app.vl.active].speed]}) catch null;
            return st;
        }
    }.f },
});

fn activePlan() ?ObjectId {
    if (app.activeKind() != .manufacture) return null;
    return @fromBackingInt(@intCast(app.vl.views[app.vl.active].target));
}

fn shownWithProgram(_: *const ui.Tile) ribbon_tiles.State {
    const id = activePlan() orelse return .{ .shown = false };
    if (programOfPlan(id) == null) return .{ .shown = false };
    return .{ .applies = viewRead(-1) != null };
}

fn layered(t: *const ui.Tile) ribbon_tiles.State {
    var st = shownWithProgram(t);
    if (st.shown and st.applies) st.applies = viewRead(-1).?.program.layers.len > 0;
    return st;
}

pub const handlers = [_]app.ButtonHandler{
    app.handler("program.centre-on-the-parts", struct {
        fn f(_: i32) void {
            const i = contextProgram() orelse return;
            const r = derived(i) orelse return;
            centreOnParts(i, (r.program orelse return).bounds());
        }
    }.f),
    app.handler("program.show-in-3d", struct {
        fn f(_: i32) void {
            const i = contextProgram() orelse return;
            showIn3d(refId(doc.state.model.machine_programs.items[i].plan));
        }
    }.f),
    app.handler("program.remove", struct {
        fn f(_: i32) void {
            const i = contextProgram() orelse return;
            const mp = doc.state.model.machine_programs.items[i].*;
            app.act(.removeMachineProgram, .{mp.id}) catch return;
            doc.state.context = .{ .plan = refId(mp.plan) };
        }
    }.f),
    app.handler("program.play", struct {
        fn f(arg: i32) void {
            const x = viewRead(arg) orelse return;
            x.play.playing = !x.play.playing;
            // From the start when at the end.
            if (x.play.playing and (x.play.t == null or x.play.t.? >= x.read.total())) x.play.t = 0;
            x.play.last_ns = platform.monotonicNs();
        }
    }.f),
    app.handler("program.to-start", struct {
        fn f(arg: i32) void {
            const x = viewRead(arg) orelse return;
            x.play.t = 0;
            x.play.playing = false;
        }
    }.f),
    app.handler("program.to-end", struct {
        fn f(arg: i32) void {
            const x = viewRead(arg) orelse return;
            x.play.t = null;
            x.play.playing = false;
        }
    }.f),
    app.handler("program.layer-back", struct {
        fn f(arg: i32) void {
            const x = viewRead(arg) orelse return;
            x.play.t = layerEnd(x.program, x.read.ends, x.play.t orelse x.read.total(), -1);
            x.play.playing = false;
        }
    }.f),
    app.handler("program.layer-on", struct {
        fn f(arg: i32) void {
            const x = viewRead(arg) orelse return;
            const t = x.play.t orelse x.read.total();
            var n = layerEnd(x.program, x.read.ends, t, 0);
            // At a layer's end already: the next one's.
            if (n <= t + 1e-9) n = layerEnd(x.program, x.read.ends, t + 1e-6, 1);
            x.play.t = n;
            x.play.playing = false;
        }
    }.f),
    app.handler("program.speed", struct {
        fn f(arg: i32) void {
            const pl = &plays[viewOf(arg) orelse return];
            pl.speed = @intCast((pl.speed + 1) % speeds.len);
        }
    }.f),
};
