//! graven command-line tool: batch runs, stage dumps and production jobs.
//! Applications own files and console output; the libraries never do.

const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const layout = @import("graven_layout");
const fontsearch = @import("graven_fontsearch");
const richtext = @import("graven_richtext");
const glyphic = @import("graven_glyphic");
const folders = @import("graven_fonts_folders");
const local_fonts = @import("graven_fonts_local");
const workbooks = @import("graven_workbooks");
const project_ = @import("graven_project");

const mcp = @import("mcp.zig");
const ext_icon_rules = @import("ext_icon_rules");
const ext_package = @import("ext_package");

const usage =
    \\usage: graven icon-check <icon.svg | extension.zip>
    \\         Checks an extension's icon (an SVG, or the icon its zip's extension.toml names)
    \\         against the rules Graven draws it by: 24-unit view box, shapes only, Style B's
    \\         ink and slot colours. Exit 0: it would be used; 1: why not.
    \\       graven svg <font file> <text> <cap height mm> <out.svg>
    \\         Renders one run of text in one face and writes its outlines as SVG.
    \\       graven msdf <font file> <text> <texels per cap height> <out.pgm>
    \\         Makes each glyph's multi-channel signed distance field and draws it back
    \\         at several sizes, plain and grown, into a greyscale sheet; reports each
    \\         field's time and its drawn area against the outline's.
    \\       graven parse <legend>
    \\         Parses a legend (text, math between dollars) and prints its objects.
    \\       graven rtf <file.rtf>
    \\         Reads an RTF file as an import would: each paragraph's settings and its
    \\         text as Graven markup, then what was left out.
    \\       graven label [--width mm] [--centre] [--bold font] [--bold-italic font] <upright font> <italic font|-> <cap height mm> <legend> <out.svg> [fallback font ...]
    \\         Sets a legend with engine v2; with an italic font, math's variables are italic.
    \\         --width breaks it into lines that wide; --centre centres each line.
    \\         --bold and --bold-italic give the family's bolds, for \\textbf and \\mathbf.
    \\       graven v2 <text font> <math font> <out.svg> [italic font]
    \\         Engine v2: sets the Leibniz series (built as objects) on three grounds: one
    \\         long row in display style, narrow rows it must break across, and a dial.
    \\       graven export [--font <file>] [--panel <name>] [--parts colours|bands] [--bed bottom|top] <document> <out.svg|out.3mf|out.xlsx>
    \\         Writes a document's panels (or the one named) as SVG, or as 3MF from their
    \\         fabrication layers; with several panels, each to <out>-<panel name>.<ext>.
    \\         Fonts are found as the GUI finds them: a fonts folder beside the document,
    \\         then $GRAVEN_FONTS or fonts/, then the installed fonts. --font sets every
    \\         style in that one font file instead. For 3MF, --parts colours (the default)
    \\         gives one part per colour, bands one per colour and height band; --bed
    \\         bottom (the default) stands each part on its lowest face, top on its top.
    \\         The examples: graven export examples/hp15c.gnf hp15c.3mf
    \\       graven export --plan <name> [--font <file>] <document> [<folder>]
    \\         Writes a manufacturing plan's files into the folder (else "<document> <plan>"
    \\         in the project's exports/ folder, or beside a document in no project
    \\         beside the document): each part's print as 3MF (what its FDM operations
    \\         make, in the plan's colours), and an SVG for each operation that cuts or
    \\         engraves a part (cuts as red hairlines, engravings filled), registered on the
    \\         part's outline. STEP: graven-fab --plan.
    \\       graven export --drawing <name> [--outline-strokes] <document> <out.svg>
    \\         Writes one drawing (a sketch's inked geometry, or a figure) as SVG, its ink
    \\         only: strokes as centrelines with stroke attributes (colour, width, caps,
    \\         joins, dashes), or with --outline-strokes as the filled outlines they make.
    \\       graven check [--font f] [--panel name] [--svg out.svg] <document>
    \\         Checks each panel made with a process profile against its limits (stroke,
    \\         gap, cap height, depths, colours, size): pass, marginal or fail, and where.
    \\       graven dump [--log] <document>
    \\         Prints a document's model as text (for reading, or as git's text converter);
    \\         --log adds its history: the file's segments and every logged step.
    \\       graven compact <document>
    \\         Folds a document's history into its model and drops it: a smaller file, with
    \\         no undo history, for example before a commit or before sharing it.
    \\       graven embed <document>
    \\         Puts the files a document names by path (3D references' STEP, linked
    \\         images) into it, as assets: the .gnf is then self-contained.
    \\       graven sheets-in <part>
    \\         Moves the sheets a part reads from its project's workbooks back into the
    \\         part (Mnemopyx, 2026-12-15: a .gnf is self-contained, no projects).
    \\       graven sheets-out <part>
    \\       graven import <in.xlsx> <out.gnf>
    \\         Moves a part's sheets into a workbook beside it, <part>-sheets.gnf, listed
    \\         in the project file (made if there is none): what read them reads them
    \\         there. Exports and checks lend a part its project's workbooks.
    \\       graven link-images <document>
    \\         Links a document's embedded images instead: each written into an images/
    \\         folder beside it (a file with the same bytes there is used as it is) and
    \\         kept by path and SHA-256, as a part in a project keeps them.
    \\       graven read-only on|off <document>
    \\         Marks a document read-only, or writable again. Graven opens a read-only
    \\         document, says so and lets it be changed in memory, but never writes over
    \\         it (no save, no autosave): it is saved under another name, as a writable
    \\         copy. The examples are read-only.
    \\       graven contrast <document>
    \\         Prints, as JSON, the tiles whose text colour is too close to the solid fill under
    \\         it to read easily (APCA Lc against what the text's size needs).
    \\       graven mcp
    \\         Serves Graven's MCP tools over stdio (contrast_check, contrast_review, and the
    \\         resource graven://contrast-review: the GUI's contrast review log).
    \\       graven describe [--title t] [--description d] <document>
    \\         Prints a document's metadata (read-only flag, title, description), read
    \\         without opening its model; with --title or --description, sets them. The
    \\         start screen lists the examples by title, the description as a tooltip.
    \\
;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len == 2 and std.mem.eql(u8, args[1], "mcp")) return mcp.serve(init, reviewDocument);
    if (args.len == 3 and std.mem.eql(u8, args[1], "contrast")) {
        var buf: [4096]u8 = undefined;
        var out = std.Io.File.stdout().writerStreaming(init.io, &buf);
        try reviewDocument(init, args[2], &out.interface);
        try out.interface.writeByte('\n');
        return out.interface.flush();
    }
    if (args.len == 6 and std.mem.eql(u8, args[1], "msdf")) return msdfSheet(init, args[2], args[3], args[4], args[5]);
    if (args.len == 6 and std.mem.eql(u8, args[1], "svg")) {
        return svg(init, args[2], args[3], args[4], args[5]);
    }
    if (args.len >= 3 and (std.mem.eql(u8, args[1], "export") or std.mem.eql(u8, args[1], "check"))) {
        const checking = std.mem.eql(u8, args[1], "check");
        var opts: ExportOptions = .{ .check = checking };
        var k: usize = 2;
        while (k + 1 < args.len and std.mem.startsWith(u8, args[k], "--")) : (k += 2) {
            if (std.mem.eql(u8, args[k], "--font")) {
                opts.font = args[k + 1];
            } else if (checking and std.mem.eql(u8, args[k], "--svg")) {
                opts.svg = args[k + 1];
            } else if (std.mem.eql(u8, args[k], "--panel")) {
                opts.panel = args[k + 1];
            } else if (!checking and std.mem.eql(u8, args[k], "--plan")) {
                opts.plan = args[k + 1];
            } else if (std.mem.eql(u8, args[k], "--drawing")) {
                opts.drawing = args[k + 1];
            } else if (std.mem.eql(u8, args[k], "--outline-strokes")) {
                // A flag: no value after it.
                opts.outline_strokes = true;
                k -= 1;
            } else if (std.mem.eql(u8, args[k], "--parts")) {
                opts.threemf.grouping = std.meta.stringToEnum(layout.threemf.Grouping, args[k + 1]) orelse break;
            } else if (std.mem.eql(u8, args[k], "--bed")) {
                opts.threemf.bed = std.meta.stringToEnum(layout.threemf.Bed, args[k + 1]) orelse break;
            } else break;
        }
        // A lone flag last before the files (the loop wants a pair).
        if (k < args.len and std.mem.eql(u8, args[k], "--outline-strokes")) {
            opts.outline_strokes = true;
            k += 1;
        }
        if (!checking and opts.plan != null and args.len - k == 1) return exportDocument(init, args[k], "", opts);
        if (!checking and opts.drawing != null and args.len - k == 2) return exportDrawing(init, args[k], args[k + 1], opts);
        if (!checking and args.len - k == 2) return exportDocument(init, args[k], args[k + 1], opts);
        if (checking and args.len - k == 1) return exportDocument(init, args[k], "", opts);
    }
    if ((args.len == 5 or args.len == 6) and std.mem.eql(u8, args[1], "v2")) {
        return v2(init, args[2], args[3], args[4], if (args.len == 6) args[5] else null);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "dump")) {
        if (args.len == 3) return dump(init, args[2], false);
        if (args.len == 4 and std.mem.eql(u8, args[2], "--log")) return dump(init, args[3], true);
    }
    if (args.len == 3 and std.mem.eql(u8, args[1], "compact")) {
        return compact(init, args[2]);
    }
    if (args.len == 4 and std.mem.eql(u8, args[1], "import")) {
        return importXlsx(init, args[2], args[3]);
    }
    if (args.len == 3 and std.mem.eql(u8, args[1], "embed")) {
        return embedFiles(init, args[2]);
    }
    if (args.len == 3 and std.mem.eql(u8, args[1], "sheets-in")) {
        return sheetsIn(init, args[2]);
    }
    if (args.len == 3 and std.mem.eql(u8, args[1], "sheets-out")) {
        return sheetsOut(init, args[2]);
    }
    if (args.len == 3 and std.mem.eql(u8, args[1], "link-images")) {
        return linkImages(init, args[2]);
    }
    if (args.len == 4 and std.mem.eql(u8, args[1], "read-only")) {
        const on = std.mem.eql(u8, args[2], "on");
        if (on or std.mem.eql(u8, args[2], "off")) return setMeta(init, args[3], .{ .read_only = on });
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "describe")) {
        var change: MetaChange = .{};
        var k: usize = 2;
        while (k + 1 < args.len and std.mem.startsWith(u8, args[k], "--")) : (k += 2) {
            if (std.mem.eql(u8, args[k], "--title")) {
                change.title = args[k + 1];
            } else if (std.mem.eql(u8, args[k], "--description")) {
                change.description = args[k + 1];
            } else break;
        }
        if (args.len - k == 1) {
            if (change.title == null and change.description == null) return printMeta(init, args[k]);
            return setMeta(init, args[k], change);
        }
    }
    if (args.len == 3 and std.mem.eql(u8, args[1], "rtf")) {
        return rtfShow(init, args[2]);
    }
    if (args.len == 3 and std.mem.eql(u8, args[1], "parse")) {
        return parse(init, args[2]);
    }
    if (args.len >= 2 and std.mem.eql(u8, args[1], "label")) {
        var flags: LabelFlags = .{};
        var k: usize = 2;
        while (k < args.len and std.mem.startsWith(u8, args[k], "--")) : (k += 1) {
            if (std.mem.eql(u8, args[k], "--centre")) {
                flags.centre = true;
            } else if (std.mem.eql(u8, args[k], "--bold") and k + 1 < args.len) {
                k += 1;
                flags.bold = args[k];
            } else if (std.mem.eql(u8, args[k], "--bold-italic") and k + 1 < args.len) {
                k += 1;
                flags.bold_italic = args[k];
            } else if (std.mem.eql(u8, args[k], "--width") and k + 1 < args.len) {
                k += 1;
                flags.width = std.fmt.parseFloat(f64, args[k]) catch null;
            } else break;
        }
        if (args.len - k >= 5) return label(init, args[k..], flags);
    }
    if (args.len == 3 and std.mem.eql(u8, args[1], "icon-check")) return iconCheck(init, args[2]);
    std.debug.print("{s}", .{usage});
    std.process.exit(2);
}

/// `graven icon-check`: an extension's icon checked as the GUI checks it.
fn iconCheck(init: std.process.Init, path: []const u8) !void {
    const io = init.io;
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, init.gpa, .limited(64 << 20));
    defer init.gpa.free(bytes);
    // An extension's zip: the file its extension.toml names as its icon.
    const icon = if (std.mem.startsWith(u8, bytes, "PK")) blk: {
        const toml = (ext_package.entry(bytes, ext_package.toml_name) orelse {
            std.debug.print("{s}: no extension.toml in it\n", .{path});
            std.process.exit(1);
        });
        const toml_text = ext_package.read(init.arena.allocator(), toml) catch "";
        const file = ext_package.tomlString(toml_text, "resources", "icon") orelse {
            std.debug.print("{s}: names no icon under [resources]: Graven makes an icon from its initials\n", .{path});
            std.process.exit(1);
        };
        const e = ext_package.entry(bytes, file) orelse {
            std.debug.print("{s}: its icon {s} is not in it\n", .{ path, file });
            std.process.exit(1);
        };
        break :blk ext_package.read(init.arena.allocator(), e) catch "";
    } else bytes;
    if (ext_icon_rules.problem(icon)) |why| {
        std.debug.print("{s}: not used: {s}\n", .{ path, why });
        std.process.exit(1);
    }
    std.debug.print("{s}: ok\n", .{path});
}

fn svg(init: std.process.Init, font_path: []const u8, text: []const u8, cap_arg: []const u8, out_path: []const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    const cap = std.fmt.parseFloat(f64, cap_arg) catch {
        std.debug.print("cap height must be a number of mm, not {s}\n", .{cap_arg});
        std.process.exit(2);
    };

    const bytes = try cwd.readFileAlloc(io, font_path, gpa, .limited(64 << 20));
    defer gpa.free(bytes);
    const face = try layout.Face.init(gpa, bytes, 0);
    defer face.deinit();
    const faces = [_]*layout.Face{face};

    var r = try layout.render.run(gpa, &faces, 0, text, cap);
    defer r.deinit();
    for (r.diagnostics) |d| std.debug.print("warning: {s} at byte {d}\n", .{ @tagName(d.kind), d.offset });

    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const outlines = try r.outlines(arena.allocator(), &faces);
    const doc = try layout.output.svg(arena.allocator(), outlines, r.design.join(r.ink), .{});
    try cwd.writeFile(io, .{ .sub_path = out_path, .data = doc });
    std.debug.print("{s}: {d} glyphs, ink {d:.3} x {d:.3} mm\n", .{ out_path, r.items.len, r.ink.width(), r.ink.height() });
}

/// The HP-15C keypad as v1 sets it, and with each legend parsed (LaTeX,
/// as a legend) and set by engine v2 where v1 set it: on one row along
/// its box, at its style's cap height, aligned as its track is.
/// Engine v2's sample: the Leibniz series set on three grounds.
fn v2(init: std.process.Init, text_path: []const u8, math_path: []const u8, out_path: []const u8, italic_path: ?[]const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    // The style context this app configures: the faces given, italic
    // variables, display style.
    var g = glyphic.Engine.init(gpa);
    defer g.deinit();
    const style = try g.addStyle("sample", .none);
    var loaded: std.ArrayList(*layout.Face) = .empty;
    defer for (loaded.items) |f| f.deinit();
    for ([_]?[]const u8{ text_path, math_path, italic_path }, [_][]const u8{ "text", "math", "italic" }) |path, name| {
        const p = path orelse continue;
        const bytes = try cwd.readFileAlloc(io, p, a, .limited(64 << 20));
        const f = try layout.Face.init(gpa, bytes, 0);
        try loaded.append(a, f);
        try g.setFace(style, name, f);
    }
    try g.setFor(style, .{ .kind = .variable }, .shape, glyphic.param.of(glyphic.param.Shape.italic));
    try g.set(style, .math_style, glyphic.param.of(glyphic.param.MathStyle.display));

    var e = try glyphic.Expr.init(gpa);
    defer e.deinit();
    _ = try glyphic.samples.leibniz(&e);
    try g.apply(&e, e.root, style);
    const r = glyphic.Resolver.init(&g, &e, &.{});

    var outs: std.ArrayList(layout.geom.Region) = .empty;
    var box: layout.geom.Box = .empty;
    // One long row; narrow rows, broken; a dial.
    var long: glyphic.ground.Rows = .{ .a = a, .origin = .{ .x = 0, .y = 0 }, .length = 160, .pitch = 14, .count = 1, .cap = 4 };
    var narrow: glyphic.ground.Rows = .{ .a = a, .origin = .{ .x = 0, .y = -24 }, .length = 75, .pitch = 16, .count = 3, .cap = 4 };
    var dial: glyphic.ground.Dial = .{ .centre = .{ .x = 120, .y = -110 }, .radius = 55, .start = std.math.pi * 0.95, .sweep = std.math.pi * 0.9, .pitch = 12, .count = 2, .cap = 3 };
    const grounds = [_]glyphic.ground.Ground{ long.ground(), narrow.ground(), dial.ground() };
    const names = [_][]const u8{ "row", "narrow rows", "dial" };
    for (grounds, names) |gr, name| {
        const s = try glyphic.setting.set(a, &r, gr, .{});
        const o = try glyphic.setting.outlines(a, s.items, 0.005);
        for (o) |ol| box = box.join(ol.bounds());
        try outs.appendSlice(a, o);
        std.debug.print("{s}: {d} lines{s}\n", .{ name, s.lines.len, if (s.overflow) ", overflow" else "" });
        for (s.missing) |m| std.debug.print("  missing U+{X:0>4}\n", .{m.cp});
    }
    const doc = try layout.output.svg(a, outs.items, box, .{ .margin = 4 });
    try cwd.writeFile(io, .{ .sub_path = out_path, .data = doc });
    std.debug.print("{s}: {d} outlines, {d:.1} x {d:.1} mm\n", .{ out_path, outs.items.len, box.width(), box.height() });
}

/// Each glyph of `text` as an MSDF `texels` texels per cap height, drawn back
/// at several sizes, plain and grown, into a greyscale PGM sheet; with each
/// field's time and its drawn area against the outline's.
fn msdfSheet(init: std.process.Init, font_path: []const u8, text: []const u8, texels_arg: []const u8, out_path: []const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    const texels = std.fmt.parseFloat(f64, texels_arg) catch {
        std.debug.print("texels per cap height must be a number, not {s}\n", .{texels_arg});
        std.process.exit(2);
    };
    const geom = layout.geom;
    const bytes = try cwd.readFileAlloc(io, font_path, gpa, .limited(64 << 20));
    defer gpa.free(bytes);
    const face = try layout.Face.init(gpa, bytes, 0);
    defer face.deinit();
    const cap = (try face.capHeight()) orelse @as(f64, @floatFromInt(face.upem)) * 0.7;
    const faces = [_]*layout.Face{face};
    var r = try layout.render.run(gpa, &faces, 0, text, cap);
    defer r.deinit();

    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    // Sizes as cap height in pixels; each drawn plain, then grown by 4 % of
    // the cap height.
    const sizes = [_]f64{ 8, 12, 16, 24, 48, 120 };
    const cell: usize = 160;
    const W: usize = cell * sizes.len;
    const H: usize = cell * 2 * r.items.len;
    const sheet = try a.alloc(u8, W * H);
    @memset(sheet, 255);
    var total_ns: u64 = 0;
    for (r.items, 0..) |item, gi| {
        const g = item.glyph;
        const o = try face.outline(g.gid);
        const t0 = std.Io.Clock.awake.now(io);
        const f = try geom.msdf.generate(a, o, .{ .scale = texels / cap, .range = 4 * texels / 32 });
        const t1 = std.Io.Clock.awake.now(io);
        const ns: u64 = @intCast(t0.durationTo(t1).toNanoseconds());
        total_ns += ns;
        const b = o.bounds();
        for (0..2) |grown| for (sizes, 0..) |size, si| {
            const px = cap / size; // font units per pixel
            const grow = if (grown == 1) 0.04 * cap else 0;
            const n: u32 = @intCast(@min(cell - 4, @as(usize, @intFromFloat(@ceil((@max(b.width(), b.height()) + 2 * grow) / px + 2)))));
            const m: geom.Affine = .{ .a = px, .d = px, .e = b.x0 - grow - px, .f = b.y0 - grow - px };
            // GRAVEN_MSDF_EXACT set: the exact outline (grown by geom.grow),
            // supersampled 4 x 4, in place of the field, to compare.
            const cov = if (platform.env("GRAVEN_MSDF_EXACT") != null) try exactCoverage(a, o, n, m, grow) else try f.rasterize(a, n, n, m, px, grow);
            const ox = si * cell + 2;
            const oy = (gi * 2 + grown) * cell + 2;
            for (0..n) |j| for (0..n) |i| {
                sheet[(oy + (n - 1 - j)) * W + ox + i] = 255 - cov[j * n + i];
            };
            if (si == sizes.len - 1 and grown == 0) {
                var s: f64 = 0;
                for (cov) |c| s += @as(f64, @floatFromInt(c)) / 255;
                const area = s * px * px;
                std.debug.print("glyph {d}: {d}x{d} field in {d:.2} ms; area {d:.1}% of the outline's\n", .{ g.gid, f.w, f.h, @as(f64, @floatFromInt(ns)) / 1e6, 100 * area / @abs(o.signedArea()) });
            }
        };
    }
    std.debug.print("{d} fields in {d:.2} ms\n", .{ r.items.len, @as(f64, @floatFromInt(total_ns)) / 1e6 });
    const header = try std.fmt.allocPrint(a, "P5\n{d} {d}\n255\n", .{ W, H });
    const file = try a.alloc(u8, header.len + sheet.len);
    @memcpy(file[0..header.len], header);
    @memcpy(file[header.len..], sheet);
    try cwd.writeFile(io, .{ .sub_path = out_path, .data = file });
}

/// Coverage of outline `o` grown by `grow`, an `n` × `n` raster whose pixel
/// (i, j) maps by `m`, from 4 x 4 samples a pixel (even-odd on the grown
/// outline's simple loops).
fn exactCoverage(a: std.mem.Allocator, o: layout.geom.Region, n: u32, m: layout.geom.Affine, grow: f64) ![]u8 {
    const geom = layout.geom;
    const g = try geom.grow.grow(a, o, grow, @max(grow, 1) / 20);
    var loops: std.ArrayList([]geom.Point) = .empty;
    for (g.wires) |c| {
        const pts = try a.alloc(geom.Point, c.segments.len);
        for (c.segments, pts) |seg, *q| q.* = seg.start();
        try loops.append(a, pts);
    }
    const out = try a.alloc(u8, @as(usize, n) * n);
    for (0..n) |j| for (0..n) |i| {
        var hits: u32 = 0;
        for (0..4) |sj| for (0..4) |si| {
            const p = m.apply(.{ .x = @as(f64, @floatFromInt(i)) + (@as(f64, @floatFromInt(si)) + 0.5) / 4, .y = @as(f64, @floatFromInt(j)) + (@as(f64, @floatFromInt(sj)) + 0.5) / 4 });
            var in = false;
            for (loops.items) |l| {
                var k = l.len - 1;
                for (0..l.len) |q| {
                    if ((l[q].y > p.y) != (l[k].y > p.y) and p.x < l[q].x + (p.y - l[q].y) * (l[k].x - l[q].x) / (l[k].y - l[q].y)) in = !in;
                    k = q;
                }
            }
            if (in) hits += 1;
        };
        out[j * n + i] = @intCast(hits * 255 / 16);
    };
    return out;
}

const ThreeMfOptions = struct {
    grouping: layout.threemf.Grouping = .colours,
    bed: layout.threemf.Bed = .bottom,
};

fn monoNow() i128 {
    return platform.monotonicNs();
}

fn msBetween(a: i128, b: i128) f64 {
    return @as(f64, @floatFromInt(b - a)) / 1e6;
}

const LabelFlags = struct {
    width: ?f64 = null,
    centre: bool = false,
    bold: ?[]const u8 = null,
    bold_italic: ?[]const u8 = null,
};

/// A legend set by glyphic in a style made of the font files given: the
/// upright text face, its italic (variables italic in math), its bolds,
/// then fallbacks; on one line, or broken into lines `--width` wide.
fn label(init: std.process.Init, args: []const [:0]const u8, flags: LabelFlags) !void {
    const gpa = init.gpa;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    const cap = std.fmt.parseFloat(f64, args[2]) catch {
        std.debug.print("cap height must be a number of mm, not {s}\n", .{args[2]});
        std.process.exit(2);
    };
    const src = args[3];
    const out_path = args[4];

    // Faces by role: text, italic if given, the bolds, then fallbacks.
    var faces: std.ArrayList(*layout.Face) = .empty;
    defer for (faces.items) |f| f.deinit();
    var roles: std.ArrayList([]const u8) = .empty;
    const load = struct {
        fn f(al: std.mem.Allocator, g: std.mem.Allocator, i: std.Io, path: []const u8) !*layout.Face {
            const bytes = try std.Io.Dir.cwd().readFileAlloc(i, path, al, .limited(64 << 20));
            return layout.Face.init(g, bytes, 0);
        }
    }.f;
    try faces.append(a, try load(a, gpa, io, args[0]));
    try roles.append(a, "text");
    const has_italic = !std.mem.eql(u8, args[1], "-");
    if (has_italic) {
        try faces.append(a, try load(a, gpa, io, args[1]));
        try roles.append(a, "italic");
    }
    if (flags.bold) |p| {
        try faces.append(a, try load(a, gpa, io, p));
        try roles.append(a, "bold");
    }
    if (flags.bold_italic) |p| {
        try faces.append(a, try load(a, gpa, io, p));
        try roles.append(a, "bold_italic");
    }
    for (args[5..], 0..) |fb, k| {
        try faces.append(a, try load(a, gpa, io, fb));
        try roles.append(a, try std.fmt.allocPrint(a, "fallback{d}", .{k + 1}));
    }
    var g = glyphic.Engine.init(gpa);
    defer g.deinit();
    const style = try g.addStyle("label", .none);
    for (faces.items, roles.items) |f, r| try g.setFace(style, r, f);
    if (has_italic) try g.setFor(style, .{ .kind = .variable }, .shape, glyphic.param.of(glyphic.param.Shape.italic));

    var e = try glyphic.Expr.init(gpa);
    defer e.deinit();
    var spans: glyphic.entry.Spans = .{};
    defer spans.deinit(gpa);
    try glyphic.latex.parse(&e, &spans, src, .legend);
    const r = glyphic.Resolver.init(&g, &e, &.{style});
    const text = faces.items[0];
    const ext = text.extents();
    const pitch = (ext.ascender - ext.descender) * cap / glyphic.faces.capUnits(text);
    var rows: glyphic.ground.Rows = .{ .a = a, .origin = .{ .x = 0, .y = 0 }, .length = flags.width orelse 1e6, .pitch = pitch, .count = 256, .cap = cap, .alignment = if (flags.centre) .centre else .start };
    const set = try glyphic.setting.set(a, &r, rows.ground(), .{});
    const outlines = try glyphic.setting.outlines(a, set.items, cap / 1000);
    var box: layout.geom.Box = .empty;
    for (outlines) |o| box = box.join(o.bounds());
    const doc = try layout.output.svg(a, outlines, box, .{});
    try cwd.writeFile(io, .{ .sub_path = out_path, .data = doc });
    for (set.missing) |m| std.debug.print("warning: U+{X:0>4} is in no face\n", .{m.cp});
    if (set.overflow) std.debug.print("warning: wider than {d} mm\n", .{flags.width orelse 0});
    std.debug.print("{s}: {d} lines, {d} items\n", .{ out_path, set.lines.len, set.items.len });
}

fn rtfShow(init: std.process.Init, path: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, path, a, .limited(64 << 20));
    const doc = richtext.rtf.read(a, bytes) catch |err| {
        std.debug.print("{s}: {s}\n", .{ path, if (err == error.NotRtf) "not an RTF file" else @errorName(err) });
        std.process.exit(1);
    };
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buf);
    const w = &out.interface;
    for (doc.fonts, 0..) |f, k| try w.print("font {d}: {s} ({s})\n", .{ k, f.name, @tagName(f.kind) });
    for (doc.paragraphs, 0..) |p, k| {
        const st = p.settings;
        try w.print("\n¶{d} {s}, indents {d:.2}/{d:.2} first {d:.2}, space {d:.2}/{d:.2} mm\n", .{ k + 1, @tagName(st.alignment), st.indent_start, st.indent_end, st.first, st.space_before, st.space_after });
        var i: usize = 0;
        while (i < p.spans.len) {
            if (p.spans[i].kind == .line_break) {
                try w.writeAll("  (line break)\n");
                i += 1;
                continue;
            }
            const look = p.spans[i].look;
            var e = i;
            while (e < p.spans.len and p.spans[e].kind != .line_break and p.spans[e].look.font == look.font and p.spans[e].look.size == look.size) e += 1;
            try w.print("  [{s} {d} pt] ", .{ if (look.font) |f| doc.fonts[f].name else "-", look.size orelse 0 });
            try richtext.writeMarkup(w, p.spans[i..e]);
            try w.writeAll("\n");
            i = e;
        }
    }
    const sk = doc.skipped;
    try w.print("\nleft out: {d} pictures, {d} footnotes, {d} objects; {d} table rows as tabbed lines; {d} fields as their text\n", .{ sk.pictures, sk.footnotes, sk.objects, sk.table_rows, sk.fields });
    try w.flush();
}

/// A legend's objects as glyphic parses it (text, math between dollars).
fn parse(init: std.process.Init, src: []const u8) !void {
    const gpa = init.gpa;
    var e = try glyphic.Expr.init(gpa);
    defer e.deinit();
    var spans: glyphic.entry.Spans = .{};
    defer spans.deinit(gpa);
    try glyphic.latex.parse(&e, &spans, src, .legend);
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try glyphic.entry.dump(&out.writer, &e, e.root);
    std.debug.print("{s}\n", .{out.written()});
}

/// Opens document `path`, or says why it cannot and exits.
fn openDocument(init: std.process.Init, path: []const u8) !struct { bytes: []u8, opened: layout.history.Opened } {
    const gpa = init.gpa;
    const bytes = std.Io.Dir.cwd().readFileAlloc(init.io, path, gpa, .limited(1 << 30)) catch |err| {
        std.debug.print("{s}: cannot be read ({s})\n", .{ path, @errorName(err) });
        std.process.exit(1);
    };
    var opened = layout.history.openFile(gpa, bytes) catch |err| {
        std.debug.print("{s}: {s}\n", .{ path, switch (err) {
            error.BadFile, error.NoModel => "not a Graven document",
            error.TooNew => "from a newer Graven",
            error.BadChecksum, error.Truncated => "damaged where its model is stored",
            else => @errorName(err),
        } });
        std.process.exit(1);
    };
    if (opened.damaged) std.debug.print("{s}: the end of the file is damaged; what it held is left out\n", .{path});
    linkedImages(init, &opened.model, path);
    return .{ .bytes = bytes, .opened = opened };
}

/// The project's workbooks lent to a part opened from it (its sheets live
/// there): read once, kept for the run.
var lent_books: ?workbooks.Lent = null;

/// Opens part `path` with its project's workbooks lent to it (see
/// `openDocument`): what reads, exports and checks a part use.
fn openPart(init: std.process.Init, path: []const u8) !struct { bytes: []u8, opened: layout.history.Opened } {
    var doc = try openDocument(init, path);
    var skipped: usize = 0;
    lent_books = try workbooks.lend(std.heap.page_allocator, init.io, &doc.opened.model, path, &skipped);
    if (skipped > 0) std.debug.print("{s}: {d} of its project's workbooks could not be read: what they hold is left out\n", .{ path, skipped });
    return .{ .bytes = doc.bytes, .opened = doc.opened };
}

/// Reads model `m`'s linked images from their files beside `path`; says
/// which could not be used (missing, or changed since they were linked).
fn linkedImages(init: std.process.Init, m: *layout.Model, path: []const u8) void {
    var arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer arena.deinit();
    const dir = std.fs.path.dirname(path) orelse ".";
    const problems = layout.linked.load(m, arena.allocator(), init.io, dir) catch return;
    for (problems) |p| std.debug.print("{s}: linked image {s} ({s}) {s}\n", .{ path, p.name, p.path, switch (p.state) {
        .changed => "was changed since it was linked: not used",
        .missing => "is missing: not used",
        .ok => "",
    } });
}

fn printWriter(w: *std.Io.Writer, id: [16]u8) !void {
    for (id[0..4]) |b| try w.print("{x:0>2}", .{b});
}

fn dump(init: std.process.Init, path: []const u8, with_log: bool) !void {
    const gpa = init.gpa;
    var doc = try openDocument(init, path);
    defer gpa.free(doc.bytes);
    defer doc.opened.model.deinit();
    defer doc.opened.history.deinit();
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buf);
    const w = &out.interface;
    // The document as it opens, unsaved steps included.
    if (doc.opened.history.read_only) try w.writeAll("read_only: true\n");
    if (doc.opened.history.title.len > 0) try w.print("title: {s}\n", .{doc.opened.history.title});
    if (doc.opened.history.description.len > 0) try w.print("description: {s}\n", .{doc.opened.history.description});
    try layout.native.dump(w, layout.Model, doc.opened.model);
    if (with_log) {
        const h = &doc.opened.history;
        try w.print("\nhistory: {d} steps after the checkpoint, the save at entry {d} of {d}\n", .{ h.stepCount(), h.saved.?.len, h.log.items.len });
        // The segments, as the file holds them.
        var i: usize = layout.native.magic.len;
        while (i < doc.bytes.len) {
            const b = layout.native.readBlock(doc.bytes, i) catch break;
            if (std.mem.eql(u8, &b.kind, &layout.history.segment_block) and b.version >= 2) {
                var arena: std.heap.ArenaAllocator = .init(gpa);
                defer arena.deinit();
                if (layout.native.decodeCopy(arena.allocator(), layout.history.Segment, b.payload)) |seg| {
                    try w.writeAll("segment: writer ");
                    try printWriter(w, seg.writer);
                    try w.print(" on \"{s}\" at {d} ({s}): entries {d} to {d}\n", .{ seg.device, seg.time, seg.tool, seg.first, seg.first + seg.entries.len });
                } else |_| try w.writeAll("segment: unreadable\n");
            }
            i = b.end;
        }
        for (h.log.items, 0..) |e, k| {
            try w.print("entry {d}, step {d}:", .{ k, e.step });
            try layout.native.dump(w, layout.history.Op, e.op);
        }
        if (doc.opened.unsaved) |u| try w.print("unsaved: {d} entries after the save, by a run on \"{s}\"\n", .{ u.entries, u.device });
    }
    try w.flush();
}

fn compact(init: std.process.Init, path: []const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    var doc = try openDocument(init, path);
    defer gpa.free(doc.bytes);
    defer doc.opened.model.deinit();
    defer doc.opened.history.deinit();
    const h = &doc.opened.history;
    if (doc.opened.unsaved) |u| std.debug.print("{s}: {d} unsaved entries (by a run on \"{s}\") are kept and folded in\n", .{ path, u.entries, u.device });
    const steps = h.stepCount();
    // The views and the read-only flag go on with it (the views copied
    // first: they live in the history's arena, which folding replaces).
    const views = try gpa.dupe(u8, doc.opened.views);
    defer gpa.free(views);
    try h.compact();
    h.views = views;
    var random: [16]u8 = undefined;
    io.random(&random);
    var host: [platform.host_name_max]u8 = undefined;
    const who: layout.history.Writer = .{ .id = layout.history.writerId(random), .device = platform.hostName(&host), .tool = layout.history.tool_version };
    const now = std.Io.Clock.real.now(io).toSeconds();
    // An archive (lib/format/native/archive.zig): the model as it stands;
    // its history is not kept in the file.
    _ = .{ who, now };
    const bytes = try layout.history.archiveBytes(h, &doc.opened.model, gpa);
    defer gpa.free(bytes);
    // Written beside it, then renamed over it: never half a file.
    var tmp_buf: [std.fs.max_path_bytes]u8 = undefined;
    const tmp = try std.fmt.bufPrint(&tmp_buf, "{s}.compacting", .{path});
    const cwd = std.Io.Dir.cwd();
    try cwd.writeFile(io, .{ .sub_path = tmp, .data = bytes });
    try cwd.rename(tmp, cwd, path, io);
    std.debug.print("{s}: {d} steps of history folded in; {d} bytes, was {d}\n", .{ path, steps, bytes.len, doc.bytes.len });
}

/// Links the embedded images of the document at `path` from an images/
/// folder beside it, writing it whole (history, views and flags kept).
fn linkImages(init: std.process.Init, path: []const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    var doc = try openDocument(init, path);
    defer gpa.free(doc.bytes);
    defer doc.opened.model.deinit();
    defer doc.opened.history.deinit();
    const h = &doc.opened.history;
    const m = &doc.opened.model;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const dir = std.fs.path.dirname(path) orelse ".";
    const images = try std.fs.path.join(a, &.{ dir, "images" });
    const list = try layout.linked.writeOut(m, a, io, dir, images);
    if (list.len == 0) {
        std.debug.print("{s}: no embedded images\n", .{path});
        return;
    }
    for (list) |l| switch (l.kind) {
        .image_file => _ = try h.do(m, .linkImageFile, .{ m.image_files.items[l.index].id, l.path, @as([]const u8, &l.sha256) }),
        .reference => _ = try h.do(m, .linkImage, .{ l.space, m.spaces.items[l.space].images.items[l.index].id, l.path, @as([]const u8, &l.sha256) }),
    };
    h.views = doc.opened.views;
    var random: [16]u8 = undefined;
    io.random(&random);
    var host: [platform.host_name_max]u8 = undefined;
    const who: layout.history.Writer = .{ .id = layout.history.writerId(random), .device = platform.hostName(&host), .tool = layout.history.tool_version };
    const now = std.Io.Clock.real.now(io).toSeconds();
    // An archive (lib/format/native/archive.zig): the model as it stands;
    // its history is not kept in the file.
    _ = .{ who, now };
    const bytes = try layout.history.archiveBytes(h, &doc.opened.model, gpa);
    defer gpa.free(bytes);
    var tmp_buf: [std.fs.max_path_bytes]u8 = undefined;
    const tmp = try std.fmt.bufPrint(&tmp_buf, "{s}.writing", .{path});
    const cwd = std.Io.Dir.cwd();
    try cwd.writeFile(io, .{ .sub_path = tmp, .data = bytes });
    try cwd.rename(tmp, cwd, path, io);
    for (list) |l| std.debug.print("{s}: linked {s} ({s})\n", .{ path, l.path, l.sha256[0..12] });
    std.debug.print("{s}: {d} bytes, was {d} (bytes already in its history stay until it is compacted)\n", .{ path, bytes.len, doc.bytes.len });
}

/// `graven import <in.xlsx> <out.gnf>`: an Excel workbook as a Graven
/// workbook (its sheets alone), as File › Import sheet makes one; what it
/// could not keep reported (for the round-trip checks,
/// scripts/xlsx-roundtrip.py).
fn importXlsx(init: std.process.Init, in_path: []const u8, out_path: []const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    // The extension picks the reader: only .xlsx here.
    if (!std.ascii.eqlIgnoreCase(std.fs.path.extension(in_path), ".xlsx")) {
        std.debug.print("{s}: only .xlsx workbooks can be imported\n", .{in_path});
        std.process.exit(1);
    }
    const bytes = try cwd.readFileAlloc(io, in_path, gpa, .limited(256 << 20));
    defer gpa.free(bytes);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var m: layout.model.Model = .init(gpa);
    defer m.deinit();
    m.workbook = true;
    const in = layout.xlsx_sheets.read(arena, &m, bytes) catch |err| {
        std.debug.print("{s}: not read ({s})\n", .{ in_path, @errorName(err) });
        std.process.exit(1);
    };
    for (in.grids) |g| _ = try m.addWorksheetGrid(g.name, g.cols, g.texts, g.merges, g.props, g.facets);
    const out = try layout.native.archive.write(gpa, &m, .{ .title = std.fs.path.stem(in_path) }, "");
    defer gpa.free(out);
    try cwd.writeFile(io, .{ .sub_path = out_path, .data = out });
    std.debug.print("{s}: {d} sheet(s), {d} renamed, {d} hidden shown, {d} array formula(s) as values, {d} other sheet(s) skipped, {d} defined name(s)\n", .{ out_path, in.grids.len, in.renamed, in.hidden, in.array_formulas, in.other_sheets, in.names });
}

/// `graven sheets-out <part>`: the part's sheets moved out of it into a
/// workbook of its project (Mnemopyx, 2026-12-13: sheets live in
/// projects), as the GUI does on opening such a part: `<part>-sheets.gnf`
/// beside it, listed in the project file, the part written again linking
/// to it (its read-only flag, title and views kept; the workbook takes its
/// read-only flag).
fn sheetsOut(init: std.process.Init, path: []const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    var doc = try openDocument(init, path);
    defer gpa.free(doc.bytes);
    defer doc.opened.model.deinit();
    defer doc.opened.history.deinit();
    const m = &doc.opened.model;
    if (!m.hasSheetsToMove()) {
        std.debug.print("{s}: no sheets to move\n", .{path});
        return;
    }
    const dir = project_.folderOf(gpa, io, path) orelse {
        std.debug.print("{s}: in no project (no {s} in its folder or above)\n", .{ path, project_.file_name });
        std.process.exit(1);
    };
    defer gpa.free(dir);
    const pf = try std.fs.path.join(gpa, &.{ dir, project_.file_name });
    defer gpa.free(pf);
    const text = try cwd.readFileAlloc(io, pf, gpa, .limited(1 << 20));
    defer gpa.free(text);
    var p = try project_.parse(gpa, text, null);
    defer p.deinit();
    const stem = std.fs.path.stem(path);
    const book_path = try std.fmt.allocPrint(gpa, "{s}{s}{s}-sheets.gnf", .{ std.fs.path.dirname(path) orelse ".", std.fs.path.sep_str, stem });
    defer gpa.free(book_path);
    if (cwd.access(io, book_path, .{})) |_| {
        std.debug.print("{s}: already there\n", .{book_path});
        std.process.exit(1);
    } else |_| {}
    const rel = if (book_path.len > dir.len + 1 and std.mem.startsWith(u8, book_path, dir) and book_path[dir.len] == std.fs.path.sep) book_path[dir.len + 1 ..] else std.fs.path.basename(book_path);
    const h = &doc.opened.history;
    var tb: [256]u8 = undefined;
    const title = std.fmt.bufPrint(&tb, "{s}: sheets", .{if (h.title.len > 0) h.title else stem}) catch stem;
    const bytes = (try layout.native.move.sheetsToWorkbook(gpa, m, .{ .title = title, .read_only = h.read_only })).?;
    defer gpa.free(bytes);
    try cwd.writeFile(io, .{ .sub_path = book_path, .data = bytes });
    const k = try p.addPart(rel);
    p.parts.items[k].kind = .workbook;
    const number = p.parts.items[k].number;
    const toml = try p.toText(gpa);
    defer gpa.free(toml);
    try cwd.writeFile(io, .{ .sub_path = pf, .data = toml });
    lent_books = try workbooks.lend(std.heap.page_allocator, io, m, path, null);
    const n = try m.sheetsMoved(number);
    h.views = doc.opened.views;
    const out = try layout.history.archiveBytes(h, m, gpa);
    defer gpa.free(out);
    try cwd.writeFile(io, .{ .sub_path = path, .data = out });
    std.debug.print("{s}: {d} sheet{s} moved to {s} (workbook {d} of the project)\n", .{ path, n, if (n == 1) "" else "s", book_path, number });
}

/// `graven embed <document>`: the files the document names by path, read
/// (relative to its folder) into it: 3D references' STEP and linked
/// images, kept as assets in the archive (Mnemopyx, 2026-12-15: a .gnf is
/// self-contained).
fn embedFiles(init: std.process.Init, path: []const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    var doc = try openDocument(init, path);
    defer gpa.free(doc.bytes);
    defer doc.opened.model.deinit();
    defer doc.opened.history.deinit();
    const m = &doc.opened.model;
    const a = m.arena.allocator();
    const dir = std.fs.path.dirname(path) orelse ".";
    var n: usize = 0;
    for (m.references3d.items) |*r| {
        if (r.data.len > 0 or r.path.len == 0) continue;
        const full = try layout.linked.resolve(a, dir, r.path);
        r.data = std.Io.Dir.cwd().readFileAlloc(io, full, a, .limited(256 << 20)) catch {
            std.debug.print("{s}: {s} could not be read\n", .{ path, full });
            std.process.exit(1);
        };
        r.sha256 = try a.dupe(u8, &layout.linked.sha256Hex(r.data));
        r.path = std.fs.path.basename(r.path);
        n += 1;
    }
    for (m.image_files.items) |*f| {
        if (f.path.len == 0) continue;
        const full = try layout.linked.resolve(a, dir, f.path);
        f.data = std.Io.Dir.cwd().readFileAlloc(io, full, a, .limited(256 << 20)) catch {
            std.debug.print("{s}: {s} could not be read\n", .{ path, full });
            std.process.exit(1);
        };
        f.sha256 = try a.dupe(u8, &layout.linked.sha256Hex(f.data));
        f.path = "";
        n += 1;
    }
    if (n == 0) {
        std.debug.print("{s}: nothing to embed\n", .{path});
        return;
    }
    const h = &doc.opened.history;
    h.views = doc.opened.views;
    const out = try layout.history.archiveBytes(h, m, gpa);
    defer gpa.free(out);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out });
    std.debug.print("{s}: {d} file{s} embedded\n", .{ path, n, if (n == 1) "" else "s" });
}

/// `graven sheets-in <part>`: the sheets the part reads from its
/// project's workbooks put back into the part, by their own IDs, and its
/// links to them made links to its own (Mnemopyx, 2026-12-15: no
/// projects; a .gnf holds everything it needs). The workbooks are left as
/// they are.
fn sheetsIn(init: std.process.Init, path: []const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    var doc = try openPart(init, path);
    defer gpa.free(doc.bytes);
    defer doc.opened.model.deinit();
    defer doc.opened.history.deinit();
    const m = &doc.opened.model;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var nums: std.ArrayList(u32) = .empty;
    try m.workbookNumbers(a, &nums);
    var map: std.AutoHashMapUnmanaged(layout.model.ObjectId, layout.model.ObjectId) = .empty;
    var extra: std.ArrayList(layout.native.PartIn) = .empty;
    for (m.workbooks) |w| {
        if (std.mem.indexOfScalar(u32, nums.items, w.number) == null) continue;
        for (w.model.sheets.items) |sh| try map.put(a, layout.model.workbookSheetId(w.number, sh.id), sh.id);
        for (try layout.native.encodeParts(a, w.model)) |pt| {
            if (std.mem.eql(u8, pt.kind, "sheets")) try extra.append(a, .{ .kind = pt.kind, .bytes = pt.bytes });
        }
    }
    if (extra.items.len == 0) {
        std.debug.print("{s}: reads no workbook's sheets\n", .{path});
        return;
    }
    m.remapSheets(&map);
    var parts: std.ArrayList(layout.native.PartIn) = .empty;
    try layout.native.freshLogic(m);
    for (try layout.native.encodeParts(a, m)) |pt| try parts.append(a, .{ .kind = pt.kind, .bytes = pt.bytes });
    try parts.appendSlice(a, extra.items);
    var whole = try layout.native.decodeParts(gpa, parts.items);
    defer whole.deinit();
    const h = &doc.opened.history;
    h.views = doc.opened.views;
    const out = try layout.history.archiveBytes(h, &whole, gpa);
    defer gpa.free(out);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out });
    std.debug.print("{s}: {d} sheet{s} moved in\n", .{ path, extra.items.len, if (extra.items.len == 1) "" else "s" });
}

/// What `setMeta` changes in a document's metadata: null leaves it.
const MetaChange = struct {
    read_only: ?bool = null,
    title: ?[]const u8 = null,
    description: ?[]const u8 = null,
};

/// Sets the metadata of the document at `path` (the read-only flag, its
/// title and description), writing it whole: its history and views kept
/// (unsaved steps in it become saved). Nothing is written when nothing
/// changes.
fn setMeta(init: std.process.Init, path: []const u8, change: MetaChange) !void {
    const gpa = init.gpa;
    const io = init.io;
    var doc = try openDocument(init, path);
    defer gpa.free(doc.bytes);
    defer doc.opened.model.deinit();
    defer doc.opened.history.deinit();
    const h = &doc.opened.history;
    const same = (change.read_only == null or change.read_only.? == h.read_only) and
        (change.title == null or std.mem.eql(u8, change.title.?, h.title)) and
        (change.description == null or std.mem.eql(u8, change.description.?, h.description));
    if (same) {
        std.debug.print("{s}: unchanged\n", .{path});
        return;
    }
    if (change.read_only) |on| h.read_only = on;
    try h.setMeta(change.title orelse h.title, change.description orelse h.description);
    h.views = doc.opened.views;
    var random: [16]u8 = undefined;
    io.random(&random);
    var host: [platform.host_name_max]u8 = undefined;
    const who: layout.history.Writer = .{ .id = layout.history.writerId(random), .device = platform.hostName(&host), .tool = layout.history.tool_version };
    const now = std.Io.Clock.real.now(io).toSeconds();
    // An archive (lib/format/native/archive.zig): the model as it stands;
    // its history is not kept in the file.
    _ = .{ who, now };
    const bytes = try layout.history.archiveBytes(h, &doc.opened.model, gpa);
    defer gpa.free(bytes);
    var tmp_buf: [std.fs.max_path_bytes]u8 = undefined;
    const tmp = try std.fmt.bufPrint(&tmp_buf, "{s}.writing", .{path});
    const cwd = std.Io.Dir.cwd();
    try cwd.writeFile(io, .{ .sub_path = tmp, .data = bytes });
    try cwd.rename(tmp, cwd, path, io);
    std.debug.print("{s}: {s}; title \"{s}\"\n", .{ path, if (h.read_only) "read-only" else "writable", h.title });
}

/// Prints the metadata of the document at `path`, read without opening
/// its model.
fn printMeta(init: std.process.Init, path: []const u8) !void {
    const gpa = init.gpa;
    const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, path, gpa, .limited(1 << 30));
    defer gpa.free(bytes);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const meta = layout.history.readMeta(arena.allocator(), bytes) orelse {
        std.debug.print("{s}: not a Graven document\n", .{path});
        return error.BadFile;
    };
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buf);
    const w = &out.interface;
    try w.print("read_only: {}\ntitle: {s}\ndescription: {s}\n", .{ meta.read_only, meta.title, meta.description });
    try w.flush();
}

// Documents ------------------------------------------------------------------

/// The installed fonts, from the font index the GUI keeps (built here when
/// there is none yet), loaded only as a style asks for one.
const InstalledFonts = struct {
    arena: std.heap.ArenaAllocator,
    gpa: std.mem.Allocator,
    io: std.Io,
    records: []const local_fonts.Record = &.{},
    names: []layout.model.FontName = &.{},
    described: []glyphic.fontspec.Described = &.{},
    faces: std.AutoHashMapUnmanaged(usize, *layout.Face) = .empty,

    fn load(f: *InstalledFonts) !void {
        const a = f.arena.allocator();
        f.records = local_fonts.load(f.io, a);
        if (f.records.len == 0) f.records = local_fonts.build(f.io, f.gpa, a, null) catch &.{};
        f.names = try a.alloc(layout.model.FontName, f.records.len);
        for (f.records, f.names) |r, *n| n.* = .{ .family = r.family, .style = r.style };
        f.described = try a.alloc(glyphic.fontspec.Described, f.records.len);
        for (f.records, f.described) |r, *d| d.* = glyphic.fontspec.measured(r.family, r.style, r.weight, r.width, r.italic);
    }

    fn catalog(f: *InstalledFonts) layout.fonts.Catalog {
        return .{ .names = f.names, .described = f.described, .ctx = f, .load = struct {
            fn get(ctx: *anyopaque, i: usize) ?*layout.Face {
                const self: *InstalledFonts = @ptrCast(@alignCast(ctx));
                if (self.faces.get(i)) |face| return face;
                const r = &self.records[i];
                const bytes = local_fonts.read(self.io, self.gpa, r) catch return null;
                defer self.gpa.free(bytes);
                const face = layout.Face.init(self.gpa, bytes, r.index) catch return null;
                self.faces.put(self.gpa, i, face) catch {
                    face.deinit();
                    return null;
                };
                return face;
            }
        }.get };
    }

    fn deinit(f: *InstalledFonts) void {
        var it = f.faces.valueIterator();
        while (it.next()) |face| face.*.deinit();
        f.faces.deinit(f.gpa);
        f.arena.deinit();
    }
};

const ExportOptions = struct {
    font: ?[]const u8 = null,
    panel: ?[]const u8 = null,
    /// A drawing (a figure: a sketch's ink context, or imported line art)
    /// written alone as SVG, in place of the panels.
    drawing: ?[]const u8 = null,
    /// With `drawing`: strokes as filled outlines, not centrelines.
    outline_strokes: bool = false,
    threemf: ThreeMfOptions = .{},
    /// graven check: the panels checked, nothing written; with `svg`, each
    /// panel drawn with its findings over it.
    check: bool = false,
    svg: ?[]const u8 = null,
    /// A manufacturing plan, by name: its files written into a folder (the
    /// output named, else its own beside the document; `layout.produce`).
    plan: ?[]const u8 = null,
    /// graven contrast (and the MCP server's contrast_review): every
    /// panel's and canvas's tiles whose text is too close to the fill under
    /// it, as a JSON array written here; nothing else written.
    review: ?*std.Io.Writer = null,
};

/// graven export: each panel of a document (or the one named) as SVG or
/// 3MF, by the output's extension; with several panels, each to
/// `<stem>-<panel name><ext>`. Fonts as the GUI finds them: the document's
/// folders first (folders.zig), then the installed ones; or, with --font,
/// every style in that one font.
/// A panel's checks, printed: each check's verdict, then every finding.
fn printChecks(init: std.process.Init, m: *const layout.Model, pi: usize, placed: *const layout.place.Placed, faces: []const *layout.Face, svg_path: ?[]const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(init.gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const name = m.nameOf(m.panels.items[pi]);
    const t0 = std.Io.Clock.awake.now(init.io);
    var cache: layout.check.Cache = .init(init.gpa);
    defer cache.deinit();
    const r = try layout.check.run(a, m, pi, placed, faces, &cache);
    const t1 = std.Io.Clock.awake.now(init.io);
    const ms = @as(f64, @floatFromInt(t0.durationTo(t1).nanoseconds)) / 1e6;
    // Again, with what the first run measured: as the GUI runs it after an
    // edit.
    var again_arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer again_arena.deinit();
    _ = try layout.check.run(again_arena.allocator(), m, pi, placed, faces, &cache);
    const warm = @as(f64, @floatFromInt(t1.durationTo(std.Io.Clock.awake.now(init.io)).nanoseconds)) / 1e6;
    std.debug.print("  again, with its shapes measured: {d:.1} ms\n", .{warm});
    const pr = r.profile orelse {
        std.debug.print("{s}: no process profile chosen: nothing to check against\n", .{name});
        return;
    };
    std.debug.print("{s}: {s}, {s} ({d:.0} ms)\n", .{ name, pr.name, @tagName(r.overall()), ms });
    std.debug.print("  {d} simulated paths\n", .{r.paths.len});
    std.debug.print("  part {d:.2} x {d:.2} x {d:.2} mm, {d} colour(s); {d} faces, {d} alike, {d} unmeasured\n", .{ r.extent[0], r.extent[1], r.extent[2], r.colours, r.faces, r.cached, r.unmeasured });
    for (std.enums.values(layout.check.Kind)) |k| {
        std.debug.print("  {s}: {s}", .{ k.label(), @tagName(r.worst.get(k)) });
        const mg = r.count(k, .marginal);
        const fl = r.count(k, .fail);
        if (mg + fl > 0) std.debug.print(" ({d} marginal, {d} failing)", .{ mg, fl });
        std.debug.print("\n", .{});
    }
    if (svg_path) |path| {
        // The panel, and over it each finding's area: marginal amber,
        // failing red; a box round one with no area.
        const base = try layout.output.panelSvg(a, placed, faces, .{});
        const g = std.mem.indexOf(u8, base, "<g transform=\"").?;
        const g_end = std.mem.indexOfScalarPos(u8, base, g, '>').? + 1;
        const end = std.mem.lastIndexOf(u8, base, "</svg>").?;
        var w: std.Io.Writer.Allocating = .init(a);
        try w.writer.writeAll(base[0..end]);
        try w.writer.writeAll(base[g..g_end]);
        for (r.paths) |pth| {
            try w.writer.print("<path fill=\"none\" stroke=\"#{x:0>2}{x:0>2}{x:0>2}\" stroke-opacity=\"0.55\" stroke-width=\"{d:.3}\" stroke-linejoin=\"round\" d=\"", .{ pth.colour.color.r, pth.colour.color.g, pth.colour.color.b, pth.width });
            for (pth.points, 0..) |q, k| try w.writer.print("{s}{d:.4} {d:.4}", .{ if (k == 0) "M" else "L", q.x, q.y });
            try w.writer.writeAll("Z\"/>\n");
        }
        for (r.findings) |f| {
            const colour = if (f.verdict == .fail) "#e0201b" else "#e000d0";
            if (f.area) |o| {
                try w.writer.print("<path fill=\"{s}\" fill-opacity=\"0.85\" d=\"", .{colour});
                for (o.wires) |cn| {
                    for (cn.segments, 0..) |sg, k| {
                        const p0 = sg.start();
                        if (k == 0) try w.writer.print("M{d:.4} {d:.4}", .{ p0.x, p0.y });
                        const p1 = sg.end();
                        try w.writer.print("L{d:.4} {d:.4}", .{ p1.x, p1.y });
                    }
                    try w.writer.writeAll("Z");
                }
                try w.writer.writeAll("\"/>\n");
            } else try w.writer.print("<rect x=\"{d:.3}\" y=\"{d:.3}\" width=\"{d:.3}\" height=\"{d:.3}\" fill=\"none\" stroke=\"{s}\" stroke-width=\"0.1\"/>\n", .{ f.box.x0, f.box.y0, f.box.width(), f.box.height(), colour });
        }
        try w.writer.writeAll("</g>\n</svg>\n");
        const safe = try a.dupe(u8, name);
        for (safe) |*ch| if (ch.* == '/' or ch.* == ' ') {
            ch.* = '-';
        };
        const ext = std.fs.path.extension(path);
        const out = try std.fmt.allocPrint(a, "{s}-{s}{s}", .{ path[0 .. path.len - ext.len], safe, ext });
        try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = out, .data = w.written() });
        std.debug.print("  drawn: {s}\n", .{out});
    }
    for (r.findings) |f| {
        std.debug.print("    {s} {s} at ({d:.2}, {d:.2})-({d:.2}, {d:.2})", .{ f.kind.label(), @tagName(f.verdict), f.box.x0, f.box.y0, f.box.x1, f.box.y1 });
        switch (f.kind) {
            .stroke, .gap => std.debug.print(" z {d:.2}-{d:.2}{s}{s}", .{ f.z[0], f.z[1], if (f.colour != null) " " else "", f.colour orelse "" }),
            .cap, .depth => std.debug.print(" {d:.3} mm", .{f.value}),
            .colours => std.debug.print(" {d}", .{f.value}),
            .corner => std.debug.print(" {d:.1} deg", .{f.value}),
            .radius, .hole => std.debug.print(" {d:.3} mm", .{f.value}),
            .piece => std.debug.print(" {d:.2} mm2", .{f.value}),
            .size => std.debug.print(" {d:.1} x {d:.1} x {d:.1}", .{ f.extent[0], f.extent[1], f.extent[2] }),
            .small_drill, .mask_web => std.debug.print(" {d:.3} mm", .{f.value}),
            .silk_on_opening, .copper_at_edge, .plated_shape => {},
        }
        std.debug.print("\n", .{});
    }
}

/// graven export --plan: plan `want`'s files (`layout.produce`) into
/// `out_dir`, else the plan's own folder beside the document.
fn writePlan(init: std.process.Init, m: *layout.Model, doc_path: []const u8, out_dir: []const u8, want: []const u8, labels: *layout.Labels, faces: []const *layout.Face) !void {
    var arena_state: std.heap.ArenaAllocator = .init(init.gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const plan = for (m.plans.items) |p| {
        if (std.mem.eql(u8, p.name, want)) break p;
    } else {
        std.debug.print("{s}: no plan named {s}; there are:\n", .{ doc_path, want });
        for (m.plans.items) |p| std.debug.print("  {s}\n", .{p.name});
        std.process.exit(1);
    };
    const dir = if (out_dir.len > 0) out_dir else try layout.produce.folder(a, doc_path, folders.projectOf(a, init.io, doc_path), plan);
    try std.Io.Dir.cwd().createDirPath(init.io, dir);
    var n: usize = 0;
    for (plan.parts) |pt| {
        const pi = m.panelIndex(pt.panel) orelse continue;
        var placed = try layout.solve(init.gpa, m, .{ .panel = pi }, labels);
        defer placed.deinit();
        const out = try layout.produce.part(a, m, plan, pi, &placed, faces);
        for (out.files) |f| {
            const path = try std.fs.path.join(a, &.{ dir, f.name });
            try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = path, .data = f.data });
            std.debug.print("{s}: {d} bytes{s}{s}\n", .{ path, f.data.len, if (f.op != null) ", operation " else "", if (f.op) |k| plan.operations[k].name else "" });
            n += 1;
        }
    }
    if (n == 0) std.debug.print("{s}: {s} makes nothing yet (its operations need processes and layers)\n", .{ doc_path, plan.name });
}

/// graven export --drawing: one drawing as SVG, its ink only (see
/// `layout.output.figureSvg`).
fn exportDrawing(init: std.process.Init, doc_path: []const u8, out_path: []const u8, opts: ExportOptions) !void {
    if (!std.ascii.eqlIgnoreCase(std.fs.path.extension(out_path), ".svg")) {
        std.debug.print("{s}: a drawing is exported as SVG: the output must end in .svg\n", .{out_path});
        std.process.exit(2);
    }
    var doc = try openPart(init, doc_path);
    defer init.gpa.free(doc.bytes);
    defer doc.opened.model.deinit();
    defer doc.opened.history.deinit();
    const m = &doc.opened.model;
    try m.syncSketchFigures(.none);
    const want = opts.drawing.?;
    const f = for (m.figures.items) |f| {
        if (std.mem.eql(u8, m.nameOf(f), want)) break f;
    } else {
        std.debug.print("{s}: no drawing named {s}; there are:\n", .{ doc_path, want });
        for (m.figures.items) |f| std.debug.print("  {s}\n", .{m.nameOf(f)});
        std.process.exit(1);
    };
    const data = try layout.output.figureSvg(init.gpa, f, .{ .title = m.nameOf(f), .outline_strokes = opts.outline_strokes });
    defer init.gpa.free(data);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = out_path, .data = data });
    std.debug.print("{s}: {s}, {d} paths, strokes as {s}, {d} bytes\n", .{ out_path, m.nameOf(f), f.paths.len, if (opts.outline_strokes) "outlines" else "centrelines", data.len });
}

fn exportDocument(init: std.process.Init, doc_path: []const u8, out_path: []const u8, opts: ExportOptions) !void {
    const gpa = init.gpa;
    const io = init.io;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ext = std.fs.path.extension(out_path);
    const as_3mf = std.ascii.eqlIgnoreCase(ext, ".3mf");
    if (std.ascii.eqlIgnoreCase(ext, ".xlsx")) {
        // Its sheets as an Excel workbook.
        var d = try openPart(init, doc_path);
        defer gpa.free(d.bytes);
        defer d.opened.model.deinit();
        defer d.opened.history.deinit();
        // Formulas calculated as the GUI does (arrays spilled), for the
        // values written beside them.
        d.opened.model.syncSheets() catch {};
        const w = try layout.xlsx_sheets.write(arena, &d.opened.model);
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = w.bytes });
        std.debug.print("{s}: {d} sheet(s){s}\n", .{ out_path, w.sheets, if (w.values_only > 0) ", some formulas as values only" else "" });
        return;
    }
    if (opts.plan == null and !opts.check and opts.review == null and !as_3mf and !std.ascii.eqlIgnoreCase(ext, ".svg")) {
        std.debug.print("{s}: the output must end in .svg or .3mf\n", .{out_path});
        std.process.exit(2);
    }
    var doc = try openPart(init, doc_path);
    defer gpa.free(doc.bytes);
    defer doc.opened.model.deinit();
    defer doc.opened.history.deinit();
    const m = &doc.opened.model;

    var dirs: folders.Folders = .init(gpa);
    defer dirs.deinit(gpa);
    var forced: folders.Folders = .init(gpa);
    defer forced.deinit(gpa);
    var installed: InstalledFonts = .{ .arena = .init(gpa), .gpa = gpa, .io = io };
    defer installed.deinit();
    var cat: layout.fonts.Catalog = undefined;
    if (opts.font) |f| {
        // Every face every style names, in this font.
        try forced.addFile(gpa, io, f);
        const name = forced.names.items[0];
        for (m.styles.items) |st| for (st.faces.items) |sf| try m.setStyleFace(st.id, sf.role, name);
        cat = forced.catalog();
    } else {
        for (try folders.dirsFor(arena, io, doc_path)) |d| try dirs.addDir(gpa, io, d);
        cat = dirs.catalog();
    }
    const default = if (forced.faces.items.len > 0) forced.faces.items[0] else if (dirs.faces.items.len > 0) dirs.faces.items[0] else blk: {
        try installed.load();
        cat = installed.catalog();
        for (0..cat.names.len) |i| if (cat.load(cat.ctx, i)) |face| break :blk face;
        std.debug.print("no fonts found: none beside the document, in fonts/ or installed\n", .{});
        std.process.exit(1);
    };
    var res = try layout.fonts.resolve(gpa, m, cat, default);
    defer res.deinit();
    if (res.substitutions.items.len > 0 and opts.font == null and dirs.faces.items.len > 0) {
        // Not all in the document's folders: the installed fonts after them.
        try installed.load();
        const joined = try layout.fonts.join(arena, dirs.catalog(), installed.catalog());
        const again = try layout.fonts.resolve(gpa, m, joined, default);
        res.deinit();
        res = again;
    }
    for (res.substitutions.items) |sub| {
        if (sub.got) |got| {
            std.debug.print("{s} {s}: not found, {s} {s} used\n", .{ sub.wanted.family, sub.wanted.style, got.family, got.style });
        } else std.debug.print("{s} {s}: not found, left out\n", .{ sub.wanted.family, sub.wanted.style });
    }
    const faces = res.faces.items;
    var labels: layout.Labels = .init(gpa, faces);
    defer labels.deinit();
    try labels.syncResolved(&res);

    if (opts.plan) |want| return writePlan(init, m, doc_path, out_path, want, &labels, faces);
    if (opts.review) |w| return reviewContrast(gpa, m, &labels, w);

    var chosen: std.ArrayList(usize) = .empty;
    for (m.panels.items, 0..) |p, pi| {
        if (opts.panel) |want| if (!std.mem.eql(u8, m.nameOf(p), want)) continue;
        try chosen.append(arena, pi);
    }
    if (chosen.items.len == 0) {
        std.debug.print("{s}: no panel{s}{s}\n", .{ doc_path, if (opts.panel != null) " named " else "", opts.panel orelse "" });
        std.process.exit(1);
    }
    const stem = out_path[0 .. out_path.len - ext.len];
    for (chosen.items) |pi| {
        const name = m.nameOf(m.panels.items[pi]);
        const path = if (chosen.items.len == 1) out_path else blk: {
            const safe = try arena.dupe(u8, name);
            for (safe) |*c| if (c.* == '/' or c.* == '\\') {
                c.* = '-';
            };
            break :blk try std.fmt.allocPrint(arena, "{s}-{s}{s}", .{ stem, safe, ext });
        };
        var placed = try layout.solve(gpa, m, .{ .panel = pi }, &labels);
        defer placed.deinit();
        if (opts.check) {
            try printChecks(init, m, pi, &placed, faces, opts.svg);
            continue;
        }
        var issues: usize = 0;
        for (placed.issues) |i| if (i.kind == .row_overflow or i.kind == .missing_glyph) {
            issues += 1;
        };
        const data = if (as_3mf) blk: {
            const p = try layout.fab.plan(arena, m, pi, &placed, faces);
            if (m.panels.items[pi].fab.layers.len == 0) std.debug.print("{s}: no fabrication layers: an empty 3MF\n", .{name});
            const slabs = try layout.fab.slabs(arena, p.steps);
            const ps = try layout.threemf.orient(arena, try layout.threemf.parts(arena, slabs, m.exportTolerance(), opts.threemf.grouping), opts.threemf.bed);
            break :blk try layout.threemf.package(arena, name, ps);
        } else try layout.output.panelSvg(arena, &placed, faces, .{});
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = data });
        std.debug.print("{s}: {s}, {d} tiles, {d} bytes{s}\n", .{ path, name, placed.tiles.len, data.len, if (issues > 0) " (with overflows or missing glyphs)" else "" });
    }
}

fn reviewDocument(init: std.process.Init, path: []const u8, w: *std.Io.Writer) anyerror!void {
    return exportDocument(init, path, "", .{ .review = w });
}

/// Every panel's and canvas's low-contrast text as a JSON array of
/// failures (`colour.contrast.writeEntryJson`) into `w`.
fn reviewContrast(gpa: std.mem.Allocator, m: *layout.model.Model, labels: *layout.Labels, w: *std.Io.Writer) !void {
    const contrast = layout.colour.contrast;
    try w.writeByte('[');
    var n: usize = 0;
    var buf: [256]u8 = undefined;
    const parents = m.panels.items.len + m.spaces.items.len;
    for (0..parents) |k| {
        const parent: layout.model.Parent = if (k < m.panels.items.len) .{ .panel = k } else .{ .space = k - m.panels.items.len };
        const pname = if (k < m.panels.items.len) m.nameOf(m.panels.items[k]) else m.nameOf(m.spaces.items[k - m.panels.items.len]);
        var placed = layout.solve(gpa, m, parent, labels) catch continue;
        defer placed.deinit();
        for (placed.issues) |iss| {
            if (iss.kind != .low_contrast) continue;
            const cs = iss.colours orelse continue;
            const tile = if (iss.tile) |t| m.tileConst(t).designator else "?";
            const where = std.fmt.bufPrint(&buf, "{s} \u{201c}{s}\u{201d}: tile {s}{s}, track {d}", .{ if (k < m.panels.items.len) "panel" else "canvas", pname, tile, if (iss.back) " back" else "", (iss.slot orelse 0) + 1 }) catch "?";
            if (n > 0) try w.writeByte(',');
            n += 1;
            try contrast.writeEntryJson(w, .{ .check = .{ .text = cs[0], .background = cs[1], .lc = iss.amount, .needed = iss.need }, .px = iss.px, .bold = false, .use = .spot, .where = where, .seen = 0 });
        }
    }
    try w.writeByte(']');
}
