//! graven-fab: parts as solids for manufacture, through OCCT
//! (zig build fab; OCCT from the prebuilt archive, or -Docct=<prefix>).

const std = @import("std");
const layout = @import("graven_layout");
const folders = @import("graven_fonts_folders");
const occt = @import("zparades_occt");
const fab = @import("occt_fab");

const usage =
    \\usage: graven-fab [--check] [--font <file>] [--panel <name>] <document> <out.step|out.3mf>
    \\         A document's panels (or the one named) as colour-FDM solids: each panel's
    \\         fabrication layers built into one solid per colour, none overlapping,
    \\         written as STEP (one named, coloured solid per filament) with a report;
    \\         with several panels, each to <out>-<panel name>.step.
    \\         As .3mf: closed meshes, one a filament, their rounded edges in them (graven
    \\         export leaves those square).
    \\         Fonts as the GUI finds them: a fonts folder beside the document, then
    \\         $GRAVEN_FONTS or fonts/; --font sets every style in that one font file.
    \\         --check also runs OCCT's checker and measures the solids' volumes (slower).
    \\         --plan <name> writes that manufacturing plan's prints instead: each part its
    \\         FDM operations make, in the plan's colours, as <folder>/<part>.step and .3mf (the
    \\         folder named in place of <out.step>; graven export --plan writes the rest).
    \\         The example: graven-fab examples/hp15c.gnf hp15c.step
    \\
;

var check_solids = false;

pub fn main(init: std.process.Init) !void {
    const args: []const [:0]const u8 = try init.minimal.args.toSlice(init.arena.allocator());
    var font: ?[]const u8 = null;
    var panel: ?[]const u8 = null;
    var plan: ?[]const u8 = null;
    var k: usize = 1;
    while (k < args.len and std.mem.startsWith(u8, args[k], "--")) : (k += 1) {
        if (std.mem.eql(u8, args[k], "--check")) {
            check_solids = true;
        } else if (std.mem.eql(u8, args[k], "--font") and k + 1 < args.len) {
            k += 1;
            font = args[k];
        } else if (std.mem.eql(u8, args[k], "--plan") and k + 1 < args.len) {
            k += 1;
            plan = args[k];
        } else if (std.mem.eql(u8, args[k], "--panel") and k + 1 < args.len) {
            k += 1;
            panel = args[k];
        } else break;
    }
    if (args.len - k == 2) return document(init, args[k], args[k + 1], font, panel, plan);
    std.debug.print("{s}", .{usage});
    std.process.exit(2);
}

fn document(init: std.process.Init, doc_path: []const u8, out_path: []const u8, font: ?[]const u8, only: ?[]const u8, plan_name: ?[]const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, doc_path, gpa, .limited(1 << 30)) catch |err| {
        std.debug.print("{s}: cannot be read ({s})\n", .{ doc_path, @errorName(err) });
        std.process.exit(1);
    };
    defer gpa.free(bytes);
    var opened = layout.history.openFile(gpa, bytes) catch |err| {
        std.debug.print("{s}: not a Graven document ({s})\n", .{ doc_path, @errorName(err) });
        std.process.exit(1);
    };
    defer {
        opened.model.deinit();
        opened.history.deinit();
    }
    const m = &opened.model;

    // The fonts: one file for every style, or the document's folders.
    var fonts: folders.Folders = .init(gpa);
    defer fonts.deinit(gpa);
    if (font) |f| {
        try fonts.addFile(gpa, io, f);
        for (m.styles.items) |st| for (st.faces.items) |sf| try m.setStyleFace(st.id, sf.role, fonts.names.items[0]);
    } else for (try folders.dirsFor(arena, io, doc_path)) |d| try fonts.addDir(gpa, io, d);
    if (fonts.faces.items.len == 0) {
        std.debug.print("no fonts: none beside the document or in fonts/ (scripts/fetch-fonts.py), and no --font\n", .{});
        std.process.exit(1);
    }
    if (font == null) try fonts.addStrokeFont(gpa);
    var res = try layout.fonts.resolve(gpa, m, fonts.catalog(), fonts.faces.items[0]);
    defer res.deinit();
    for (res.substitutions.items) |sub| std.debug.print("{s} {s}: not found{s}\n", .{ sub.wanted.family, sub.wanted.style, if (sub.got != null) ", another style used" else ", left out" });
    const faces = res.faces.items;
    var labels: layout.Labels = .init(gpa, faces);
    defer labels.deinit();
    try labels.syncResolved(&res);

    if (plan_name) |want| {
        const mp = for (m.plans.items) |p| {
            if (std.mem.eql(u8, p.name, want)) break p.*;
        } else {
            std.debug.print("{s}: no plan named {s}\n", .{ doc_path, want });
            std.process.exit(1);
        };
        try std.Io.Dir.cwd().createDirPath(io, out_path);
        var failed = false;
        for (mp.parts) |pt| {
            const pi = m.panelIndex(layout.model.refId(pt.panel)) orelse continue;
            if (only) |w| if (!std.mem.eql(u8, m.nameOf(m.panels.items[pi]), w)) continue;
            if (!try onePart(gpa, io, m, pi, out_path, &labels, faces, mp)) failed = true;
        }
        if (failed) std.process.exit(1);
        return;
    }
    var chosen: std.ArrayList(usize) = .empty;
    for (m.panels.items, 0..) |p, pi| {
        if (p.part.fab.layers.len == 0) continue;
        if (only) |want| if (!std.mem.eql(u8, m.nameOf(p), want)) continue;
        try chosen.append(arena, pi);
    }
    if (chosen.items.len == 0) {
        std.debug.print("{s}: no panel with fabrication layers{s}{s}\n", .{ doc_path, if (only != null) " named " else "", only orelse "" });
        std.process.exit(1);
    }
    const ext = std.fs.path.extension(out_path);
    const stem = out_path[0 .. out_path.len - ext.len];
    var failed = false;
    for (chosen.items) |pi| {
        const path = if (chosen.items.len == 1) out_path else try std.fmt.allocPrint(arena, "{s}-{s}{s}", .{ stem, m.nameOf(m.panels.items[pi]), if (ext.len > 0) ext else ".step" });
        if (!try onePart(gpa, io, m, pi, path, &labels, faces, null)) failed = true;
    }
    if (failed) std.process.exit(1);
}

/// Builds and writes one part; false when its solids are not sound. With
/// a plan, what its FDM operations print, into folder `path` (nothing when
/// they print none of it).
fn onePart(gpa: std.mem.Allocator, io: std.Io, m: *layout.Model, panel: usize, path_or_dir: []const u8, labels: *layout.Labels, faces: []const *layout.Face, mp: ?layout.model.manufacture.Plan) !bool {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var placed = try layout.solve(gpa, m, .{ .panel = panel }, labels);
    defer placed.deinit();
    var rounding: fab.Rounding = .{ .gpa = gpa };
    if (mp == null and std.ascii.eqlIgnoreCase(std.fs.path.extension(path_or_dir), ".3mf"))
        return write3mf(io, path_or_dir, try layout.produce.panel3mf(a, m, panel, &placed, faces, .bottom, rounding.rounder()));
    const p = try layout.fab.plan(a, m, panel, &placed, faces);
    const stack = m.panels.items[panel].part.fab;
    const names = try a.alloc([]const u8, stack.layers.len);
    for (stack.layers, names) |l, *n| n.* = l.name;
    var clock = fab.Clock.start();
    var total = fab.Clock.start();

    const name = m.nameOf(m.panels.items[panel]);
    std.debug.print("{s}: {d} layers, {d} steps\n", .{ name, stack.layers.len, p.steps.len });
    const layer_h: f64 = if (m.processOf(panel)) |pr| pr.limits().layer orelse 0 else 0;
    for (p.off_layers) |li| std.debug.print("  flag: {s}: depth not a whole number of {d} mm layers\n", .{ names[li], layer_h });
    var path = path_or_dir;
    const body = if (mp) |pl| blk: {
        const out = try layout.produce.part(a, m, pl, panel, &placed, faces, rounding.rounder());
        if (out.printed.slabs.len == 0) {
            std.debug.print("  {s} prints none of it\n", .{pl.name});
            return true;
        }
        for (out.files) |f| if (std.mem.endsWith(u8, f.name, ".3mf")) {
            _ = try write3mf(io, try std.fs.path.join(a, &.{ path_or_dir, f.name }), f);
        };
        path = try std.fmt.allocPrint(a, "{s}/{s}.step", .{ path_or_dir, out.print_stem });
        break :blk out.printed;
    } else try layout.fab.body(a, p.steps, try layout.fab.rounds(a, stack));
    std.debug.print("  2D: {d} slabs in {d:.0} ms\n", .{ body.slabs.len, clock.lap() });
    const r = fab.build(gpa, a, body, .{ .trace = true, .check = check_solids }) catch |err| {
        std.debug.print("  OCCT: {s}\n", .{fab.lastError()});
        return err;
    };
    defer r.deinit(gpa);
    for (r.skipped) |s| std.debug.print("  skipped: {s}\n", .{s});
    var sound = true;
    for (r.parts) |part| {
        std.debug.print("  {s}: {d:.3} mm³ (from the 2D regions {d:.3}){s}\n", .{ part.colour.name, part.volume, part.expected, if (part.valid) "" else ", NOT VALID" });
        // (What rounding edges takes off is not in the 2D volume.)
        if (!part.valid or (body.rounds.len == 0 and @abs(part.volume - part.expected) > 1e-6 * @max(1, part.expected))) sound = false;
    }

    var doc: occt.doc.Doc = undefined;
    doc.init() catch |e| return fab.noted(e);
    defer doc.deinit();
    try r.addTo(&doc, name, a);
    _ = clock.lap();
    _ = doc.saveStep(io, path, null) catch |e| {
        const err = fab.noted(e);
        std.debug.print("  writing {s}: {s}\n", .{ path, fab.lastError() });
        return err;
    };
    std.debug.print("  wrote {s} in {d:.0} ms ({d:.0} ms in all)\n", .{ path, clock.lap(), total.lap() });
    return sound;
}

/// Writes print `f` at `path`; false when edges it should round are square.
fn write3mf(io: std.Io, path: []const u8, f: layout.produce.File) !bool {
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = f.data });
    std.debug.print("  wrote {s}, {d} bytes{s}\n", .{ path, f.data.len, if (f.square) ", its edges left SQUARE: they could not be rounded" else "" });
    return !f.square;
}
