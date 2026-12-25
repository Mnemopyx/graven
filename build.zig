const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    // DVUI, SDL and the C libraries (HarfBuzz, Brotli, FreeType) are built
    // ReleaseFast whatever -Doptimize is, so a Debug build draws at a
    // usable speed (under Xvfb a Debug SDL made a frame take seconds);
    // -Dfast-deps=false builds them with -Doptimize, to debug them.
    const fast_deps = b.option(bool, "fast-deps", "Build DVUI, SDL and the C libraries ReleaseFast whatever -Doptimize is (default true)") orelse true;
    const dep_optimize: std.builtin.OptimizeMode = if (fast_deps) .ReleaseFast else optimize;

    // HarfBuzz, from its single-file amalgamation, built with zig c++ so it
    // shares Zig's C++ runtime (libc++).
    const hb_src = b.dependency("harfbuzz", .{}).path("src");
    const harfbuzz = b.addLibrary(.{
        .name = "harfbuzz",
        .linkage = .static,
        .root_module = b.createModule(.{ .target = target, .optimize = dep_optimize, .link_libcpp = true }),
    });
    harfbuzz.root_module.addCSourceFile(.{
        .file = hb_src.path(b, "harfbuzz.cc"),
        .flags = &.{ "-std=c++17", "-DHB_NO_FEATURES_H", "-fno-exceptions", "-fno-rtti" },
    });
    // Zig 0.17 has no @cImport: HarfBuzz's headers become a module here.
    const hb_c = b.addTranslateC(.{ .root_source_file = b.path("lib/hb/hb.h"), .target = target, .optimize = optimize });
    hb_c.addIncludePath(hb_src);
    hb_c.defineCMacro("HB_NO_FEATURES_H", null);
    const hb = hb_c.createModule();
    hb.linkLibrary(harfbuzz);

    // Brotli's decoder (C), for WOFF2 fonts.
    const brotli_src = b.dependency("brotli", .{}).path("c");
    const brotli_dec = b.addLibrary(.{
        .name = "brotlidec",
        .linkage = .static,
        .root_module = b.createModule(.{ .target = target, .optimize = dep_optimize, .link_libc = true }),
    });
    brotli_dec.root_module.addIncludePath(brotli_src.path(b, "include"));
    brotli_dec.root_module.addCSourceFiles(.{
        .root = brotli_src,
        .files = &.{
            "common/constants.c",         "common/context.c",   "common/dictionary.c", "common/platform.c",
            "common/shared_dictionary.c", "common/transform.c", "dec/bit_reader.c",    "dec/decode.c",
            "dec/huffman.c",              "dec/state.c",
        },
    });
    const brotli_c = b.addTranslateC(.{ .root_source_file = b.path("lib/brotli/brotli.h"), .target = target, .optimize = optimize });
    brotli_c.addIncludePath(brotli_src.path(b, "include"));
    const brotli = brotli_c.createModule();
    brotli.linkLibrary(brotli_dec);

    // Libraries, dependencies one way only: topo <- geom <- font <- glyphic <- layout;
    // core <- colour <- sheet <- layout (docs/source-layout.md).
    const testdata = b.createModule(.{ .root_source_file = b.path("lib/testdata/root.zig") });
    // Sheets that live in extensions (their CSV files), for the library's
    // tests of reading them.
    for ([_][2][]const u8{
        .{ "iso_metric_coarse_csv", "extensions/fasteners/sheets/iso-metric-coarse.csv" },
        .{ "unified_inch_csv", "extensions/fasteners/sheets/unified-inch.csv" },
        .{ "fdm_filaments_csv", "extensions/filaments/sheets/fdm-filaments.csv" },
    }) |f| testdata.addAnonymousImport(f[0], .{ .root_source_file = b.path(f[1]) });
    // zparades (github.com/Mnemopyx/zparades, a package in build.zig.zon,
    // pinned by commit; `zig build --fork=../zparades` builds against a
    // local checkout): exact 2D geometry, constraints, sketches, the
    // builder, and its OCCT side, which brings OCCT with it.
    //   -Docct=<prefix>   an OCCT install built with zparades'
    //                     scripts/build-occt.sh instead of the prebuilt
    //                     archive for the target (a target with no prebuilt
    //                     yet, such as macOS).
    const occt_prefix = b.option([]const u8, "occt", "OCCT install prefix, instead of the prebuilt archive for the target");
    const zp = if (occt_prefix) |p|
        b.dependency("zparades", .{ .target = target, .optimize = optimize, .occt = p })
    else
        b.dependency("zparades", .{ .target = target, .optimize = optimize });
    const topo = zp.module("zparades");
    // Graven's geometry: its operations over the library's curves.
    const geom = b.addModule("graven_geom", .{
        .root_source_file = b.path("lib/geom/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zparades", .module = topo }},
    });
    const font = b.addModule("graven_font", .{
        .root_source_file = b.path("lib/font/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "hb", .module = hb },
            .{ .name = "brotli", .module = brotli },
            .{ .name = "graven_geom", .module = geom },
            .{ .name = "graven_testdata", .module = testdata },
        },
    });
    // Styled text as readers find it (RTF first), for importing.
    const richtext = b.addModule("graven_richtext", .{
        .root_source_file = b.path("lib/richtext/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    // Glyphic: the legend engine (objects, parameters, style contexts,
    // entry syntaxes, layout and setting).
    const glyphic = b.addModule("graven_glyphic", .{
        .root_source_file = b.path("lib/glyphic/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "graven_font", .module = font },
            .{ .name = "graven_geom", .module = geom },
            .{ .name = "graven_testdata", .module = testdata },
        },
    });
    // Constraints, generic: unknowns, a least-change solver and its
    // analysis, dimensions, units and expressions (sketches and layouts).
    const constraint = zp.module("zparades_constraint");
    // Parametric sketches: geometry held by constraints, solved together.
    const sketch = zp.module("zparades_sketch");

    // Keyboards: key positions (ISO 9995 grid) and layouts, where bindings
    // and cases of sorts resolve keys named by position or symbol.
    const keys = b.addModule("graven_keys", .{
        .root_source_file = b.path("lib/keys/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    // AssemblyScript's syntax, asc's parser ported (Mnemopyx, 2026-12-22):
    // depends on nothing else of Graven.
    const assemblyscript = b.addModule("graven_assemblyscript", .{
        .root_source_file = b.path("lib/assemblyscript/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Castle, the AssemblyScript compiler (Mnemopyx, 2026-12-22):
    // sheets' formulas and AssemblyScript to Wasm. Depends
    // on nothing of Graven but the parser.
    const castle = b.addModule("graven_castle", .{
        .root_source_file = b.path("lib/castle/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_assemblyscript", .module = assemblyscript }},
    });

    // What runs Castle's Wasm, one for a program: its own expressions and
    // the GUI's extensions (WAMR; fetched on first use).
    const wamr = wamrModule(b, target, optimize, dep_optimize) orelse return;
    const castle_wamr = b.addModule("graven_castle_wamr", .{
        .root_source_file = b.path("lib/castle/wamr.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wamr", .module = wamr },
            .{ .name = "graven_castle", .module = castle },
            .{ .name = "graven_assemblyscript", .module = assemblyscript },
        },
    });

    // What every model shares (ids, import sources); colours; the sheet
    // model (sheets as model, view and controller: the model a library
    // of its own, docs/source-layout.md).
    // lib/core: the logical models only, depending on nothing (Mnemopyx,
    // 2026-12-13). What formulas find cells through is in
    // lib/sheet/cells.
    const core = b.addModule("graven_core", .{
        .root_source_file = b.path("lib/core/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const colour = b.addModule("graven_colour", .{
        .root_source_file = b.path("lib/colour/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    // gom4z (the Graven Object Model, MIT; moved out of lib/core/typed
    // 2026-12-19): run-time types, single inheritance. Pinned by commit in
    // build.zig.zon; to build against a local checkout: --fork=../gom4z.
    const gom = b.dependency("gom4z", .{ .target = target, .optimize = optimize }).module("gom4z");
    const sheet = b.addModule("graven_sheet", .{
        .root_source_file = b.path("lib/sheet/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "graven_core", .module = core },
            .{ .name = "graven_colour", .module = colour },
            .{ .name = "graven_testdata", .module = testdata },
            .{ .name = "zparades", .module = topo },
            .{ .name = "zparades_constraint", .module = constraint },
            .{ .name = "gom4z", .module = gom },
            .{ .name = "graven_castle", .module = castle },
            .{ .name = "graven_castle_wamr", .module = castle_wamr },
        },
    });

    // The interface's own models (tracks of tiles: the ribbon), no GUI
    // (Mnemopyx, 2026-12-15: MVC for UI as well as CAD elements).
    const ui_mod = b.addModule("graven_ui", .{
        .root_source_file = b.path("lib/ui/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_core", .module = core }},
    });

    // Work off the event thread: lanes, cancelling, drains (Mnemopyx,
    // 2026-12-23). Imports nothing; the only starter of threads.
    const jobs = b.addModule("graven_jobs", .{
        .root_source_file = b.path("lib/jobs/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const layout = b.addModule("graven_layout", .{
        .root_source_file = b.path("lib/layout/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "graven_geom", .module = geom },
            .{ .name = "graven_font", .module = font },
            .{ .name = "graven_richtext", .module = richtext },
            .{ .name = "graven_testdata", .module = testdata },
            .{ .name = "zparades_sketch", .module = sketch },
            .{ .name = "zparades", .module = topo },
            .{ .name = "zparades_constraint", .module = constraint },
            .{ .name = "graven_glyphic", .module = glyphic },
            .{ .name = "graven_keys", .module = keys },
            .{ .name = "graven_core", .module = core },
            .{ .name = "graven_colour", .module = colour },
            .{ .name = "graven_sheet", .module = sheet },
            .{ .name = "gom4z", .module = gom },
        },
    });
    const tools = b.addModule("graven_tools", .{
        .root_source_file = b.path("lib/tools/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "graven_layout", .module = layout }, .{ .name = "graven_jobs", .module = jobs } },
    });

    // The file formats Graven reads or writes itself (lib/format, one
    // module each, docs/source-layout.md); STEP, glTF and OBJ go through
    // zparades and OCCT. A format imports the model it reads and writes;
    // the document still imports some formats back while it is split up
    // (module imports may go both ways).
    const format_mods = .{
        .csv = b.addModule("graven_format_csv", .{ .root_source_file = b.path("lib/format/csv/root.zig"), .target = target, .optimize = optimize }),
        .rtf = b.addModule("graven_format_rtf", .{ .root_source_file = b.path("lib/format/rtf/root.zig"), .target = target, .optimize = optimize }),
        .toml = b.addModule("graven_format_toml", .{ .root_source_file = b.path("lib/format/toml/root.zig"), .target = target, .optimize = optimize }),
        .svg = b.addModule("graven_format_svg", .{ .root_source_file = b.path("lib/format/svg/root.zig"), .target = target, .optimize = optimize }),
        .stl = b.addModule("graven_format_stl", .{ .root_source_file = b.path("lib/format/stl/root.zig"), .target = target, .optimize = optimize }),
        .threemf = b.addModule("graven_format_threemf", .{ .root_source_file = b.path("lib/format/threemf/root.zig"), .target = target, .optimize = optimize }),
        .gerber = b.addModule("graven_format_gerber", .{ .root_source_file = b.path("lib/format/gerber/root.zig"), .target = target, .optimize = optimize }),
        .xlsx = b.addModule("graven_format_xlsx", .{ .root_source_file = b.path("lib/format/xlsx/root.zig"), .target = target, .optimize = optimize }),
        .native = b.addModule("graven_format_native", .{ .root_source_file = b.path("lib/format/native/root.zig"), .target = target, .optimize = optimize }),
        .@"export" = b.addModule("graven_format_export", .{ .root_source_file = b.path("lib/format/export/root.zig"), .target = target, .optimize = optimize }),
        // Raster images' formats and properties (std and core only).
        // Machine programs (G-code) read for simulation (std, core, zip).
        .gcode = b.addModule("graven_format_gcode", .{ .root_source_file = b.path("lib/format/gcode/root.zig"), .target = target, .optimize = optimize }),
        .image = b.addModule("graven_format_image", .{ .root_source_file = b.path("lib/format/image/root.zig"), .target = target, .optimize = optimize }),
        // A container, not a format of its own (only std).
        .zip = b.addModule("graven_format_zip", .{ .root_source_file = b.path("lib/format/zip/root.zig"), .target = target, .optimize = optimize }),
    };
    const format_list = [_]struct { []const u8, *std.Build.Module }{
        .{ "csv", format_mods.csv },       .{ "rtf", format_mods.rtf },       .{ "toml", format_mods.toml },
        .{ "svg", format_mods.svg },       .{ "stl", format_mods.stl },       .{ "threemf", format_mods.threemf },
        .{ "gerber", format_mods.gerber }, .{ "native", format_mods.native }, .{ "export", format_mods.@"export" },
        .{ "xlsx", format_mods.xlsx },
    };
    for (format_list) |f| {
        const mod = f[1];
        mod.addImport("graven_core", core);
        mod.addImport("graven_geom", geom);
        mod.addImport("graven_font", font);
        mod.addImport("graven_layout", layout);
        mod.addImport("graven_testdata", testdata);
    }
    format_mods.image.addImport("graven_core", core);
    format_mods.gcode.addImport("graven_core", core);
    format_mods.gcode.addImport("graven_format_zip", format_mods.zip);
    layout.addImport("graven_format_gcode", format_mods.gcode);
    layout.addImport("graven_format_image", format_mods.image);
    ui_mod.addImport("graven_format_toml", format_mods.toml);
    format_mods.rtf.addImport("graven_richtext", richtext);
    format_mods.gerber.addImport("graven_format_threemf", format_mods.threemf);
    format_mods.native.addImport("graven_glyphic", glyphic);
    format_mods.native.addImport("graven_sheet", sheet);
    format_mods.native.addImport("graven_format_zip", format_mods.zip);
    format_mods.native.addImport("graven_format_toml", format_mods.toml);
    format_mods.xlsx.addImport("graven_format_zip", format_mods.zip);
    richtext.addImport("graven_format_rtf", format_mods.rtf);
    sheet.addImport("graven_format_csv", format_mods.csv);
    layout.addImport("graven_format_svg", format_mods.svg);
    layout.addImport("graven_format_stl", format_mods.stl);
    layout.addImport("graven_format_threemf", format_mods.threemf);
    layout.addImport("graven_format_gerber", format_mods.gerber);
    layout.addImport("graven_format_native", format_mods.native);
    layout.addImport("graven_format_xlsx", format_mods.xlsx);
    const format = b.addModule("graven_format", .{
        .root_source_file = b.path("lib/format/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_core", .module = core }},
    });
    for (format_list) |f| format.addImport(b.fmt("graven_format_{s}", .{f[0]}), f[1]);
    format.addImport("graven_format_image", format_mods.image);
    format.addImport("graven_format_gcode", format_mods.gcode);

    // Font search: describing, searching and comparing fonts from any
    // source. A separate tool's library; Graven may use it too.
    const fontsearch = b.addModule("graven_fontsearch", .{
        .root_source_file = b.path("lib/fontsearch/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "hb", .module = hb },
            .{ .name = "graven_geom", .module = geom },
            .{ .name = "graven_font", .module = font },
            .{ .name = "graven_testdata", .module = testdata },
        },
    });

    // What differs between systems, chosen by the target: constants, the
    // environment, home and host name, Graven's folders, font folders, a
    // monotonic clock, absolute paths.
    const platform = b.addModule("graven_platform", .{
        .root_source_file = b.path("lib/platform/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    // A line edited at a terminal, with its history.
    const line = b.addModule("graven_line", .{
        .root_source_file = b.path("lib/line/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    const castle_step = b.step("castle", "Build castle: AssemblyScript at a prompt, compiled, or served to editors (zig-out/bin/castle)");
    const castle_app = b.createModule(.{
        .root_source_file = b.path("apps/castle/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "graven_castle_wamr", .module = castle_wamr },
            .{ .name = "graven_castle", .module = castle },
            .{ .name = "graven_line", .module = line },
            .{ .name = "graven_platform", .module = platform },
        },
    });
    castle_step.dependOn(&b.addInstallArtifact(b.addExecutable(.{ .name = "castle", .root_module = castle_app }), .{}).step);

    // The placement's profiling clock.
    layout.addImport("graven_platform", platform);

    // Configuration: TOML files, shared and local.
    const config = b.addModule("graven_config", .{
        .root_source_file = b.path("lib/config/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_format_toml", .module = format_mods.toml }},
    });

    // The local font source (installed fonts and the index cache), shared
    // by graven-fonts and Graven.
    const fonts_local = b.createModule(.{
        .root_source_file = b.path("apps/fonts/local.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "graven_fontsearch", .module = fontsearch },
            .{ .name = "graven_font", .module = font },
            .{ .name = "graven_platform", .module = platform },
        },
    });

    // A document's font folders (beside it, and the shared one), loaded as
    // a catalog: the GUI and the CLI find fonts the same way.
    const fonts_folders = b.createModule(.{
        .root_source_file = b.path("apps/fonts/folders.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "graven_layout", .module = layout },
            .{ .name = "graven_fontsearch", .module = fontsearch },
            .{ .name = "graven_platform", .module = platform },
            .{ .name = "graven_glyphic", .module = glyphic },
        },
    });

    // Applications.
    const cli = b.addExecutable(.{
        .name = "graven",
        .root_module = b.createModule(.{
            .root_source_file = b.path("apps/cli/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "graven_richtext", .module = richtext },
                .{ .name = "graven_layout", .module = layout },
                .{ .name = "graven_fontsearch", .module = fontsearch },
                .{ .name = "graven_glyphic", .module = glyphic },
                .{ .name = "graven_fonts_folders", .module = fonts_folders },
                .{ .name = "graven_fonts_local", .module = fonts_local },
                .{ .name = "graven_platform", .module = platform },
            },
        }),
    });
    cli.root_module.addAnonymousImport("ext_icon_rules", .{ .root_source_file = b.path("apps/gui/ext_icon_rules.zig") });
    cli.root_module.addAnonymousImport("ext_package", .{ .root_source_file = b.path("apps/gui/ext_package.zig") });
    b.installArtifact(cli);
    const run_cli = b.addRunArtifact(cli);
    run_cli.addPassthruArgs();
    b.step("run", "Run the graven CLI").dependOn(&run_cli.step);

    // The font tool: graven-fonts index | search | show | families | install | remove | convert.
    const fonts_tool = b.addExecutable(.{
        .name = "graven-fonts",
        .root_module = b.createModule(.{
            .root_source_file = b.path("apps/fonts/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "graven_fontsearch", .module = fontsearch },
                .{ .name = "graven_font", .module = font },
                .{ .name = "graven_platform", .module = platform },
            },
        }),
    });
    b.installArtifact(fonts_tool);

    // OCCT 8.0.1, part of Graven (decided 2026-12-01): the GUI (3D views,
    // STEP files, 3D references) and graven-fab link it, through zparades'
    // zparades_occt module (OCCT linked into whatever imports it). Missing
    // while the target's archive is fetched (the build runs again then) or
    // when the target has none: zparades' `occt` step then says why.
    // The command-line tools (graven, graven-fonts) do not need it.
    const zparades_occt: ?*std.Build.Module = zp.builder.modules.get("zparades_occt");
    const occt_missing = &zp.builder.top_level_steps.get("occt").?.step;

    // GUI editor: zig build gui (fetches DVUI and SDL3 on first use).
    const gui_step = b.step("gui", "Build and run the GUI editor");
    const gui_build_step = b.step("gui-build", "Build the GUI editor without running it");
    if (zparades_occt == null) {
        gui_step.dependOn(occt_missing);
        gui_build_step.dependOn(occt_missing);
    } else {
        if (b.lazyDependency("dvui", .{ .target = target, .optimize = dep_optimize, .backend = .sdl3 })) |dvui_dep| {
            // FreeType 2.14.1's autohinter subtracts from an empty contour's
            // sentinel (LONG_MIN) when it adjusts accents (aflatin.c, vertical
            // separation): harmless as compiled for release, but a trap in a
            // Debug build's C sanitizer, on ā, ē and the like. The same
            // dependency DVUI links, so its sanitizer is off for FreeType alone.
            if (dvui_dep.builder.lazyDependency("freetype", .{ .target = target, .optimize = dep_optimize })) |ft| {
                ft.artifact("freetype").root_module.sanitize_c = .off;
            }
            const gui = b.addExecutable(.{
                .name = "graven-gui",
                .root_module = b.createModule(.{
                    .root_source_file = b.path("apps/gui/main.zig"),
                    .target = target,
                    .optimize = optimize,
                    .imports = &.{
                        .{ .name = "dvui", .module = dvui_dep.module("dvui_sdl3") },
                        .{ .name = "graven_layout", .module = layout },
                        .{ .name = "graven_config", .module = config },
                        .{ .name = "graven_fontsearch", .module = fontsearch },
                        .{ .name = "graven_fonts_local", .module = fonts_local },
                        .{ .name = "graven_fonts_folders", .module = fonts_folders },
                        .{ .name = "graven_richtext", .module = richtext },
                        .{ .name = "graven_glyphic", .module = glyphic },
                        .{ .name = "graven_platform", .module = platform },
                        .{ .name = "graven_keys", .module = keys },
                        .{ .name = "graven_ui", .module = ui_mod },
                        .{ .name = "graven_jobs", .module = jobs },
                        .{ .name = "graven_tools", .module = tools },
                        .{ .name = "graven_core", .module = core },
                    },
                }),
            });
            // Its 3D views, STEP files and 3D references, through OCCT.
            gui.root_module.addImport("graven_occt3d", occtView3d(b, target, optimize, zparades_occt.?, layout, platform, topo));
            gui.root_module.addImport("graven_editor_fonts", editorFonts(b) orelse return);
            addWasmWidgets(b, gui.root_module, target, optimize, zparades_occt.?, topo);
            const install_gui = b.addInstallArtifact(gui, .{});
            const run_gui = b.addRunArtifact(gui);
            run_gui.step.dependOn(&install_gui.step);
            run_gui.addPassthruArgs();
            gui_step.dependOn(&run_gui.step);
            gui_build_step.dependOn(&install_gui.step);
        }
    }
    // The GUI driven without a screen: Graven's frames under DVUI's testing
    // backend, its widgets found by tag (apps/gui/harness_test.zig).
    const gui_test_step = b.step("gui-test", "Drive the GUI headless: a quick set of tests (gui-test-all: every one)");
    const gui_test_all_step = b.step("gui-test-all", "Drive the GUI headless: every test, the examples made in it among them (slow)");
    // Only the GUI tests whose names hold this text (`-Dgui-filter=tabs`):
    // a change to the interface runs the tests about it.
    const gui_filter = b.option([]const u8, "gui-filter", "Run only the GUI tests whose names contain this");
    if (zparades_occt == null) {
        gui_test_step.dependOn(occt_missing);
        gui_test_all_step.dependOn(occt_missing);
    } else {
        if (b.lazyDependency("dvui", .{ .target = target, .optimize = optimize, .backend = .testing })) |dvui_dep| {
            const t = b.addTest(.{ .root_module = b.createModule(.{
                .root_source_file = b.path("apps/gui/harness_test.zig"),
                .target = target,
                .optimize = optimize,
                .link_libc = true,
                .imports = &.{
                    .{ .name = "dvui", .module = dvui_dep.module("dvui_testing") },
                    .{ .name = "graven_layout", .module = layout },
                    .{ .name = "graven_config", .module = config },
                    .{ .name = "graven_fontsearch", .module = fontsearch },
                    .{ .name = "graven_fonts_local", .module = fonts_local },
                    .{ .name = "graven_fonts_folders", .module = fonts_folders },
                    .{ .name = "graven_richtext", .module = richtext },
                    .{ .name = "graven_glyphic", .module = glyphic },
                    .{ .name = "graven_platform", .module = platform },
                    .{ .name = "graven_keys", .module = keys },
                    .{ .name = "graven_ui", .module = ui_mod },
                    .{ .name = "graven_jobs", .module = jobs },
                    .{ .name = "graven_tools", .module = tools },
                    .{ .name = "graven_core", .module = core },
                },
            }) });
            t.root_module.addImport("graven_occt3d", occtView3d(b, target, optimize, zparades_occt.?, layout, platform, topo));
            t.root_module.addImport("graven_editor_fonts", editorFonts(b) orelse return);
            addWasmWidgets(b, t.root_module, target, optimize, zparades_occt.?, topo);
            const run = b.addRunArtifact(t);
            // From the repository's root: the examples and their fonts.
            run.setCwd(b.path("."));
            // A scratch config and font index; no message of the day.
            run.setEnvironmentVariable("GRAVEN_CONFIG_DIR", "/tmp/graven-gui-test/config");
            run.setEnvironmentVariable("GRAVEN_FONTS_INDEX", "/tmp/graven-gui-test/fonts-index.json");
            run.setEnvironmentVariable("GRAVEN_MOTD_URL", "none");
            // Which tests run is chosen when they run (`chosen` in the
            // harness), so the test program is built once for any choice.
            if (gui_filter) |f| run.setEnvironmentVariable("GRAVEN_GUI_FILTER", f);
            run.has_side_effects = true;
            gui_test_step.dependOn(&run.step);
            const run_all = b.addRunArtifact(t);
            run_all.setCwd(b.path("."));
            run_all.setEnvironmentVariable("GRAVEN_CONFIG_DIR", "/tmp/graven-gui-test/config");
            run_all.setEnvironmentVariable("GRAVEN_FONTS_INDEX", "/tmp/graven-gui-test/fonts-index.json");
            run_all.setEnvironmentVariable("GRAVEN_MOTD_URL", "none");
            run_all.setEnvironmentVariable("GRAVEN_GUI_FILTER", gui_filter orelse "*");
            run_all.has_side_effects = true;
            gui_test_all_step.dependOn(&run_all.step);
        }
    }

    // Library tests.
    const test_step = b.step("test", "Run library tests");
    // Only the library tests whose names hold this text
    // (`-Dtest-filter=constraint`).
    const test_filter = b.option([]const u8, "test-filter", "Run only the library tests whose names contain this");
    const filters: []const []const u8 = if (test_filter) |f| b.dupeStrings(&.{f}) else &.{};
    // (zparades' own tests are in its repository.)
    for ([_]*std.Build.Module{ geom, font, core, colour, sheet, ui_mod, format, format_mods.csv, format_mods.rtf, format_mods.toml, format_mods.svg, format_mods.stl, format_mods.threemf, format_mods.gerber, format_mods.native, format_mods.zip, format_mods.xlsx, format_mods.image, format_mods.gcode, layout, config, fontsearch, richtext, fonts_local, fonts_folders, glyphic, platform }) |mod| {
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = mod })).step);
    }
    // Jobs: lanes, that nothing else starts threads (it reads the sources,
    // so it always runs), and the sketch solver on them.
    const run_jobs = b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = jobs }));
    run_jobs.setCwd(b.path("."));
    run_jobs.has_side_effects = true;
    test_step.dependOn(&run_jobs.step);
    const run_job_solver = b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = b.createModule(.{
        .root_source_file = b.path("lib/jobs/solver_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "zparades_sketch", .module = sketch }, .{ .name = "graven_jobs", .module = jobs } },
    }) }));
    test_step.dependOn(&run_job_solver.step);
    // The canvas laid out on its lane.
    const run_placing = b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/placing_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "graven_layout", .module = layout }, .{ .name = "graven_jobs", .module = jobs }, .{ .name = "graven_platform", .module = platform }, .{ .name = "graven_testdata", .module = testdata } },
    }) }));
    test_step.dependOn(&run_placing.step);
    // Saves and recovery logs written on theirs.
    const run_saving = b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/saving_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "graven_layout", .module = layout }, .{ .name = "graven_jobs", .module = jobs }, .{ .name = "graven_platform", .module = platform } },
    }) }));
    test_step.dependOn(&run_saving.step);
    // A plan's files written on theirs (through OCCT, where there is one).
    const run_plan_files: ?*std.Build.Step.Run = if (zparades_occt) |occt| b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/plan_files_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "graven_layout", .module = layout }, .{ .name = "graven_jobs", .module = jobs }, .{ .name = "graven_occt3d", .module = occtView3d(b, target, optimize, occt, layout, platform, topo) }, .{ .name = "graven_testdata", .module = testdata } },
    }) })) else null;
    if (run_plan_files) |r| test_step.dependOn(&r.step);
    // What tools are made with, and the rules every tool keeps.
    const run_tools = b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = tools }));
    run_tools.setCwd(b.path("."));
    run_tools.has_side_effects = true;
    test_step.dependOn(&run_tools.step);
    b.step("tools-test", "Run the rules every tool keeps (lib/tools)").dependOn(&run_tools.step);
    const jobs_test_step = b.step("jobs-test", "Run the tests of work off the event thread (lib/jobs)");
    jobs_test_step.dependOn(&run_jobs.step);
    jobs_test_step.dependOn(&run_job_solver.step);
    jobs_test_step.dependOn(&run_placing.step);
    jobs_test_step.dependOn(&run_saving.step);
    if (run_plan_files) |r| jobs_test_step.dependOn(&r.step);
    // The GUI's window-free logic (hot edges' timing).
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/dwell.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);
    // Cut planes in 3D views: a mesh's section.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/section3d.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);
    // Ambient occlusion baked into a mesh's vertices.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/ao.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/labels.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_config", .module = config }},
    }) })).step);
    // The interface's language: catalogues and their chains.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/i18n.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_config", .module = config }},
    }) })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/locale.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    }) })).step);
    // The action registry: names, modes, keymaps, checked when built.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/actions.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_keys", .module = keys }},
    }) })).step);
    // Keyboards: positions and layouts.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = keys })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = line, .filters = filters })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = assemblyscript, .filters = filters })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = castle, .filters = filters })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = castle_wamr, .filters = filters })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = castle_app, .filters = filters })).step);
    // Pane layouts: names, built-ins, reading the config.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/layouts.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);
    // The views: splits, tabs, maximizing.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/views.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);
    // The GUI's text sample.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/text_sample.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_layout", .module = layout }},
    }) })).step);
    // The example documents, read as files.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("examples/examples_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_layout", .module = layout }},
    }) })).step);
    // Digraphs: the table, the user's pairs, typing one.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/digraphs.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);
    // The scintillating cursor's frames.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/cursor.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);
    // Display correction's curve.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/display.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);
    // The background grid's decades and strengths.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/grid.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);

    // The OCCT bridge: zig build occt-test (zparades' OCCT test), fab.
    const fab_mods: FabModules = .{ .layout = layout, .folders = fonts_folders, .platform = platform, .topo = topo };
    const occt_test_step = b.step("occt-test", "Build and run zparades' OCCT test against the OCCT Graven links");
    occt_test_step.dependOn(&zp.builder.top_level_steps.get("occt-test").?.step);
    // Call timing (Mnemopyx, 2026-12-20): Zig and Wasm calls each way, a
    // rendezvous; always ReleaseFast.
    {
        const bench_step = b.step("call-bench", "Time calls between Zig and Wasm (WAMR), and a rendezvous (ReleaseFast)");
        if (wamrModule(b, target, .ReleaseFast, .ReleaseFast)) |bench_wamr| {
            const wasm = b.addExecutable(.{ .name = "call_wasm", .root_module = b.createModule(.{
                .root_source_file = b.path("bench/call_wasm.zig"),
                .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }),
                .optimize = .ReleaseFast,
            }) });
            wasm.entry = .disabled;
            wasm.rdynamic = true;
            const bm = b.createModule(.{ .root_source_file = b.path("bench/call_bench.zig"), .target = target, .optimize = .ReleaseFast, .link_libc = true });
            bm.addImport("wamr", bench_wamr);
            bm.addAnonymousImport("call_wasm", .{ .root_source_file = wasm.getEmittedBin() });
            const exe = b.addExecutable(.{ .name = "call-bench", .root_module = bm });
            bench_step.dependOn(&b.addRunArtifact(exe).step);
        }
    }
    // Castle's formulas checked and timed.
    {
        const check_step = b.step("castle-check", "Compile and run 10,000 formulas with Castle and WAMR: each run's value against a fresh one's, the known values, and times (-Doptimize=ReleaseFast)");
        const m = b.createModule(.{ .root_source_file = b.path("bench/castle_check.zig"), .target = target, .optimize = optimize, .link_libc = true, .imports = &.{
            .{ .name = "graven_castle_wamr", .module = castle_wamr },
            .{ .name = "graven_layout", .module = layout },
            .{ .name = "graven_sheet", .module = sheet },
        } });
        const run = b.addRunArtifact(b.addExecutable(.{ .name = "castle-check", .root_module = m }));
        run.addPassthruArgs();
        check_step.dependOn(&run.step);
    }
    // Castle's AssemblyScript against asc's.
    {
        const damage_step = b.step("castle-damage", "Ask Castle's language server about broken programs (-- <times each> <seed> <file for the last one> <programs…>)");
        const damage = b.addRunArtifact(b.addExecutable(.{ .name = "castle-damage", .root_module = b.createModule(.{
            .root_source_file = b.path("bench/castle_damage.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "graven_castle", .module = castle }},
        }) }));
        damage.addPassthruArgs();
        damage_step.dependOn(&damage.step);
        const asc_step = b.step("castle-asc", "Compile the same AssemblyScript with Castle and asc and compare problems and results (-- <a built assemblyscript package> [programs] [seed]; needs node)");
        const exe = b.addExecutable(.{ .name = "castle-asc", .root_module = b.createModule(.{
            .root_source_file = b.path("bench/castle-asc/compile.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "graven_castle", .module = castle }},
        }) });
        const run = b.addSystemCommand(&.{"node"});
        run.addFileArg(b.path("bench/castle-asc/compare.mjs"));
        run.addArtifactArg(exe);
        run.addPassthruArgs();
        asc_step.dependOn(&run.step);
    }
    // Extensions packed, without the GUI.
    {
        const step = b.step("extensions", "Compile and pack Graven's extensions, the examples among them (zig-out/extensions)");
        for (builtin_extensions ++ example_extensions) |id|
            step.dependOn(&b.addInstallFile(packageExtension(b, id), b.fmt("extensions/{s}.zip", .{id})).step);
    }
    const fab_step = b.step("fab", "Build graven-fab (parts as solids, through OCCT)");
    if (zparades_occt) |o| addOcctBridge(b, target, optimize, o, fab_mods, fab_step) else fab_step.dependOn(occt_missing);
}

/// The Graven modules graven-fab uses.
const FabModules = struct { layout: *std.Build.Module, folders: *std.Build.Module, platform: *std.Build.Module, topo: *std.Build.Module };

fn addOcctBridge(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, zparades_occt: *std.Build.Module, mods: FabModules, fab_step: *std.Build.Step) void {
    // The example extension (a Gridfinity bin generator) run headless
    // through Graven's geometry imports: zig build ext-test.
    {
        const wamr = b.modules.get("graven_castle_wamr").?.import_table.get("wamr").?;
        const geom_host = b.createModule(.{
            .root_source_file = b.path("bridge/occt/wasm_geom.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "wamr", .module = wamr },
                .{ .name = "zparades", .module = mods.topo },
                .{ .name = "zparades_occt", .module = zparades_occt },
            },
        });
        const ext_mod = b.createModule(.{ .root_source_file = b.path("bridge/occt/test/ext_main.zig"), .target = target, .optimize = optimize });
        ext_mod.addImport("zparades_occt", zparades_occt);
        ext_mod.addImport("zparades", mods.topo);
        ext_mod.addImport("wamr", wamr);
        ext_mod.addImport("wasm_geom", geom_host);
        ext_mod.addAnonymousImport("gridfinity_wasm", .{ .root_source_file = zigWasm(b, "gridfinity") });
        const ext_exe = b.addExecutable(.{ .name = "ext-test", .root_module = ext_mod });
        const ext_step = b.step("ext-test", "Run the Gridfinity extension headless through the geometry imports");
        ext_step.dependOn(&b.addRunArtifact(ext_exe).step);
        // The same bins from the AssemblyScript Gridfinity
        // (extensions/gridfinity-as), compiled by Castle.
        const as_step = b.step("ext-test-as", "Run the AssemblyScript Gridfinity, compiled by Castle, through the geometry imports");
        const as_wasm = assemblyScriptWasm(b, "gridfinity-as");
        const as_run = b.addRunArtifact(ext_exe);
        as_run.addFileArg(as_wasm);
        as_step.dependOn(&as_run.step);
    }

    // graven-fab: parts' fabrication plans built into solids.
    const fab = b.createModule(.{
        .root_source_file = b.path("bridge/occt/fab.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "zparades_occt", .module = zparades_occt },
            .{ .name = "zparades", .module = mods.topo },
            .{ .name = "graven_layout", .module = mods.layout },
            .{ .name = "graven_platform", .module = mods.platform },
        },
    });
    const fab_mod = b.createModule(.{ .root_source_file = b.path("apps/fab/main.zig"), .target = target, .optimize = optimize });
    fab_mod.addImport("zparades_occt", zparades_occt);
    fab_mod.addImport("occt_fab", fab);
    fab_mod.addImport("graven_layout", mods.layout);
    fab_mod.addImport("graven_fonts_folders", mods.folders);
    const fab_exe = b.addExecutable(.{ .name = "graven-fab", .root_module = fab_mod });
    const install_fab = b.addInstallArtifact(fab_exe, .{});
    fab_step.dependOn(&install_fab.step);
}

/// The GUI's 3D module through OCCT (bridge/occt/view3d.zig); OCCT comes
/// linked with `zparades_occt`.
/// The faces built into the GUI (the owner, 2026-12-05): Source Serif 4,
/// the flow editor's default, from Adobe's release (fetched on first use),
/// as `files` (name, bytes); null until the package is fetched.
fn editorFonts(b: *std.Build) ?*std.Build.Module {
    const dep = b.lazyDependency("source_serif_4", .{}) orelse return null;
    const wf = b.addWriteFiles();
    const faces = [_][]const u8{ "SourceSerif4-Regular.ttf", "SourceSerif4-It.ttf", "SourceSerif4-Semibold.ttf", "SourceSerif4-Bold.ttf", "SourceSerif4-BoldIt.ttf" };
    var src: std.ArrayList(u8) = .empty;
    src.appendSlice(b.allocator, "//! Faces built into Graven (generated by build.zig).\npub const File = struct { name: []const u8, bytes: []const u8 };\npub const files = [_]File{\n") catch @panic("OOM");
    for (faces) |f| {
        _ = wf.addCopyFile(dep.path(b.fmt("source-serif-4.005_Desktop/TTF/{s}", .{f})), f);
        src.appendSlice(b.allocator, b.fmt("    .{{ .name = \"{s}\", .bytes = @embedFile(\"{s}\") }},\n", .{ f, f })) catch @panic("OOM");
    }
    src.appendSlice(b.allocator, "};\n") catch @panic("OOM");
    return b.createModule(.{ .root_source_file = wf.add("editor_fonts.zig", src.items) });
}

fn occtView3d(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, zparades_occt: *std.Build.Module, layout: *std.Build.Module, platform: *std.Build.Module, topo: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("bridge/occt/view3d.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "zparades_occt", .module = zparades_occt },
            .{ .name = "zparades", .module = topo },
            .{ .name = "graven_layout", .module = layout },
            .{ .name = "graven_platform", .module = platform },
        },
    });
}

/// WAMR (WebAssembly Micro Runtime) built from its sources with zig cc and
/// zig c++, as its CMake would with WAMR_BUILD_FAST_JIT=1, the classic
/// interpreter beside it, no WASI and no libc-builtin (the GUI's Wasm
/// widgets are freestanding). Fast JIT exists only for x86-64; another
/// target gets the classic interpreter alone. Returns its API
/// (wasm_export.h) as a module linking the library, or null while the
/// lazy packages are being fetched.
fn wamrModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, dep_optimize: std.builtin.OptimizeMode) ?*std.Build.Module {
    const wamr_dep = b.lazyDependency("wamr", .{}) orelse return null;
    const t = target.result;
    const x64 = t.cpu.arch == .x86_64;
    const windows = t.os.tag == .windows;
    const jit = x64 and (windows or t.os.tag == .linux);
    const asmjit_dep: ?*std.Build.Dependency = if (jit) (b.lazyDependency("asmjit", .{}) orelse return null) else null;
    const w = wamr_dep.path("");
    const lib = b.addLibrary(.{
        .name = "wamr",
        .linkage = .static,
        .root_module = b.createModule(.{ .target = target, .optimize = dep_optimize, .link_libc = true, .link_libcpp = jit or windows }),
    });
    const m = lib.root_module;
    // UBSan traps on WAMR's deliberate unaligned reads (LEB128, bytecode).
    m.sanitize_c = .off;
    const plat = if (windows) "windows" else if (t.os.tag == .macos) "darwin" else "linux";
    const incs = [_][]const u8{
        "core/iwasm/interpreter",       "core/iwasm/include",  "core/iwasm/common",
        "core/shared/mem-alloc",        "core/shared/utils",   "core/shared/utils/uncommon",
        "core/shared/platform/include", "core/iwasm/fast-jit",
    };
    for (incs) |i| m.addIncludePath(wamr_dep.path(i));
    m.addIncludePath(wamr_dep.path(b.fmt("core/shared/platform/{s}", .{plat})));
    if (t.os.tag == .macos) {
        // Included there, never used; not among the macOS headers Zig has.
        const missing = b.addWriteFiles();
        _ = missing.add("sys/timeb.h", "");
        m.addIncludePath(missing.getDirectory());
    }
    const defs = [_][2][]const u8{
        .{ "BH_MALLOC", "wasm_runtime_malloc" }, .{ "BH_FREE", "wasm_runtime_free" },
        .{ "WASM_ENABLE_INTERP", "1" },          .{ "WASM_ENABLE_FAST_INTERP", "0" },
        .{ "WASM_ENABLE_AOT", "0" },             .{ "WASM_ENABLE_LIBC_BUILTIN", "0" },
        .{ "WASM_ENABLE_LIBC_WASI", "0" },       .{ "WASM_ENABLE_BULK_MEMORY", "1" },
        .{ "WASM_ENABLE_REF_TYPES", "1" },       .{ "WASM_ENABLE_SIMD", "0" },
        .{ "WASM_ENABLE_SHARED_MEMORY", "1" },   .{ "WASM_ENABLE_MULTI_MODULE", "0" },
        .{ "WASM_ENABLE_MINI_LOADER", "0" },     .{ "WASM_ENABLE_SHRUNK_MEMORY", "1" },
        .{ "WASM_GLOBAL_HEAP_SIZE", "0" },
    };
    for (defs) |d| m.addCMacro(d[0], d[1]);
    // Unasked, WAMR takes 64-bit atomics from zig cc to be lacking, and
    // growing a shared memory then waits for ever for a lock it holds.
    m.addCMacro("WASM_UINT64_IS_ATOMIC", "1");
    // Bounds checked by guard pages and signals; on Windows that is MSVC's
    // __try, which MinGW lacks, so there the checks are in code.
    const hw = if (windows) "1" else "0";
    m.addCMacro("WASM_DISABLE_HW_BOUND_CHECK", hw);
    m.addCMacro("WASM_DISABLE_STACK_HW_BOUND_CHECK", hw);
    // The Fast JIT compiles on threads of its own. WAMR's 128 KiB stack
    // for them is too small in the GUI: glibc counts the static TLS in a
    // thread's stack (the GUI's is large) and refuses with EINVAL.
    m.addCMacro("APP_THREAD_STACK_SIZE_DEFAULT", "(4 * 1024 * 1024)");
    m.addCMacro("APP_THREAD_STACK_SIZE_MIN", "(256 * 1024)");
    if (jit) {
        m.addCMacro("WASM_ENABLE_FAST_JIT", "1");
        m.addCMacro("WASM_ENABLE_LAZY_JIT", "1");
    }
    m.addCMacro(if (x64) "BUILD_TARGET_X86_64" else if (t.cpu.arch == .aarch64) "BUILD_TARGET_AARCH64" else "BUILD_TARGET_GENERAL", "");
    if (windows) {
        m.addCMacro("BH_PLATFORM_WINDOWS", "");
        m.addCMacro("HAVE_STRUCT_TIMESPEC", "");
        m.addCMacro("_WINSOCK_DEPRECATED_NO_WARNINGS", "");
        m.linkSystemLibrary("ws2_32", .{});
    } else {
        m.addCMacro(if (t.os.tag == .macos) "BH_PLATFORM_DARWIN" else "BH_PLATFORM_LINUX", "");
        m.addCMacro("_GNU_SOURCE", "");
        if (t.os.tag == .linux) m.addCMacro("WASM_HAVE_MREMAP", "1");
    }
    const cflags: []const []const u8 = &.{ "-std=gnu99", "-fno-sanitize=undefined", "-Wno-everything" };
    m.addCSourceFiles(.{ .root = w, .flags = cflags, .files = &.{
        "core/shared/mem-alloc/ems/ems_alloc.c",        "core/shared/mem-alloc/ems/ems_gc.c",
        "core/shared/mem-alloc/ems/ems_hmu.c",          "core/shared/mem-alloc/ems/ems_kfc.c",
        "core/shared/mem-alloc/mem_alloc.c",            "core/shared/utils/bh_assert.c",
        "core/shared/utils/bh_bitmap.c",                "core/shared/utils/bh_common.c",
        "core/shared/utils/bh_hashmap.c",               "core/shared/utils/bh_leb128.c",
        "core/shared/utils/bh_list.c",                  "core/shared/utils/bh_log.c",
        "core/shared/utils/bh_queue.c",                 "core/shared/utils/bh_vector.c",
        "core/shared/utils/runtime_timer.c",            "core/iwasm/common/wasm_application.c",
        "core/iwasm/common/wasm_blocking_op.c",         "core/iwasm/common/wasm_c_api.c",
        "core/iwasm/common/wasm_exec_env.c",            "core/iwasm/common/wasm_loader_common.c",
        "core/iwasm/common/wasm_memory.c",              "core/iwasm/common/wasm_native.c",
        "core/iwasm/common/wasm_runtime_common.c",      "core/iwasm/common/wasm_shared_memory.c",
        "core/iwasm/interpreter/wasm_interp_classic.c", "core/iwasm/interpreter/wasm_loader.c",
        "core/iwasm/interpreter/wasm_runtime.c",
    } });
    if (windows) {
        m.addCSourceFiles(.{ .root = w, .flags = cflags, .files = &.{
            "core/shared/platform/windows/platform_init.c", "core/shared/platform/windows/win_clock.c",
            "core/shared/platform/windows/win_malloc.c",    "core/shared/platform/windows/win_memmap.c",
            "core/shared/platform/windows/win_socket.c",    "core/shared/platform/windows/win_thread.c",
            "core/shared/platform/windows/win_time.c",      "core/shared/platform/windows/win_util.c",
            "core/shared/platform/common/memory/mremap.c",
        } });
        m.addCSourceFiles(.{ .root = w, .flags = &.{"-std=c++17"}, .files = &.{"core/shared/platform/windows/win_atomic.cpp"} });
    } else {
        m.addCSourceFiles(.{ .root = w, .flags = cflags, .files = &.{
            b.fmt("core/shared/platform/{s}/platform_init.c", .{plat}),
            "core/shared/platform/common/posix/posix_blocking_op.c",
            "core/shared/platform/common/posix/posix_malloc.c",
            "core/shared/platform/common/posix/posix_memmap.c",
            "core/shared/platform/common/posix/posix_sleep.c",
            "core/shared/platform/common/posix/posix_thread.c",
            "core/shared/platform/common/posix/posix_time.c",
        } });
    }
    // The call into a host function: per ABI, in assembly where WAMR has it.
    if (x64) {
        m.addAssemblyFile(wamr_dep.path(if (windows) "core/iwasm/common/arch/invokeNative_mingw_x64.s" else "core/iwasm/common/arch/invokeNative_em64.s"));
    } else if (t.cpu.arch == .aarch64) {
        m.addAssemblyFile(wamr_dep.path("core/iwasm/common/arch/invokeNative_aarch64.s"));
    } else {
        m.addCSourceFiles(.{ .root = w, .flags = cflags, .files = &.{"core/iwasm/common/arch/invokeNative_general.c"} });
    }
    if (asmjit_dep) |a| {
        const aj = [_][]const u8{
            "ASMJIT_STATIC",     "ASMJIT_NO_DEPRECATED", "ASMJIT_NO_BUILDER",    "ASMJIT_NO_COMPILER",      "ASMJIT_NO_JIT",
            "ASMJIT_NO_LOGGING", "ASMJIT_NO_TEXT",       "ASMJIT_NO_VALIDATION", "ASMJIT_NO_INTROSPECTION", "ASMJIT_NO_INTRINSICS",
            "ASMJIT_NO_AARCH64", "ASMJIT_NO_AARCH32",
        };
        for (aj) |d| m.addCMacro(d, "");
        m.addIncludePath(a.path("src"));
        m.addCSourceFiles(.{ .root = w, .flags = cflags, .files = &.{
            "core/iwasm/fast-jit/fe/jit_emit_compare.c",    "core/iwasm/fast-jit/fe/jit_emit_const.c",
            "core/iwasm/fast-jit/fe/jit_emit_control.c",    "core/iwasm/fast-jit/fe/jit_emit_conversion.c",
            "core/iwasm/fast-jit/fe/jit_emit_exception.c",  "core/iwasm/fast-jit/fe/jit_emit_function.c",
            "core/iwasm/fast-jit/fe/jit_emit_memory.c",     "core/iwasm/fast-jit/fe/jit_emit_numberic.c",
            "core/iwasm/fast-jit/fe/jit_emit_parametric.c", "core/iwasm/fast-jit/fe/jit_emit_table.c",
            "core/iwasm/fast-jit/fe/jit_emit_variable.c",   "core/iwasm/fast-jit/jit_codecache.c",
            "core/iwasm/fast-jit/jit_codegen.c",            "core/iwasm/fast-jit/jit_compiler.c",
            "core/iwasm/fast-jit/jit_dump.c",               "core/iwasm/fast-jit/jit_frontend.c",
            "core/iwasm/fast-jit/jit_ir.c",                 "core/iwasm/fast-jit/jit_regalloc.c",
        } });
        const cxx: []const []const u8 = &.{ "-std=c++17", "-fno-sanitize=undefined", "-Wno-everything" };
        m.addCSourceFiles(.{ .root = w, .flags = cxx, .files = &.{"core/iwasm/fast-jit/cg/x86-64/jit_codegen_x86_64.cpp"} });
        m.addCSourceFiles(.{ .root = a.path("src/asmjit"), .flags = cxx, .files = &.{
            "core/archtraits.cpp",   "core/assembler.cpp",   "core/builder.cpp",      "core/codeholder.cpp",
            "core/codewriter.cpp",   "core/compiler.cpp",    "core/constpool.cpp",    "core/cpuinfo.cpp",
            "core/emithelper.cpp",   "core/emitter.cpp",     "core/emitterutils.cpp", "core/environment.cpp",
            "core/errorhandler.cpp", "core/formatter.cpp",   "core/func.cpp",         "core/funcargscontext.cpp",
            "core/globals.cpp",      "core/inst.cpp",        "core/jitallocator.cpp", "core/jitruntime.cpp",
            "core/logger.cpp",       "core/operand.cpp",     "core/osutils.cpp",      "core/ralocal.cpp",
            "core/rapass.cpp",       "core/rastack.cpp",     "core/string.cpp",       "core/support.cpp",
            "core/target.cpp",       "core/type.cpp",        "core/virtmem.cpp",      "core/zone.cpp",
            "core/zonehash.cpp",     "core/zonelist.cpp",    "core/zonestack.cpp",    "core/zonetree.cpp",
            "core/zonevector.cpp",   "x86/x86assembler.cpp", "x86/x86builder.cpp",    "x86/x86compiler.cpp",
            "x86/x86emithelper.cpp", "x86/x86formatter.cpp", "x86/x86func.cpp",       "x86/x86instapi.cpp",
            "x86/x86instdb.cpp",     "x86/x86operand.cpp",   "x86/x86rapass.cpp",
        } });
    }
    // Its embedding API as a Zig module (Zig 0.17 has no @cImport).
    const api = b.addTranslateC(.{ .root_source_file = wamr_dep.path("core/iwasm/include/wasm_export.h"), .target = target, .optimize = optimize, .link_libc = true });
    const mod = api.createModule();
    mod.linkLibrary(lib);
    return mod;
}

/// Extension `id`'s module, from its `main.zig`: built for
/// wasm32-freestanding.
fn zigWasm(b: *std.Build, id: []const u8) std.Build.LazyPath {
    const exe = b.addExecutable(.{
        .name = id,
        .root_module = b.createModule(.{
            .root_source_file = b.path(b.fmt("extensions/{s}/main.zig", .{id})),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }),
            .optimize = .ReleaseSmall,
        }),
    });
    exe.entry = .disabled;
    exe.rdynamic = true;
    // A small module: 64 KiB of stack, memory as it needs.
    exe.stack_size = 64 * 1024;
    return exe.getEmittedBin();
}

fn isFile(b: *std.Build, path: []const u8) bool {
    const sub = if (b.root.sub_path.len == 0) path else b.fmt("{s}/{s}", .{ b.root.sub_path, path });
    b.root.root_dir.handle.access(b.graph.io, sub, .{}) catch return false;
    return true;
}

/// Extension `id`'s module, from its `main.ts`: compiled by Castle for the
/// machine that builds. It may import the SDK (sdk/assemblyscript) and the
/// other files of its directory.
fn assemblyScriptWasm(b: *std.Build, id: []const u8) std.Build.LazyPath {
    const run = b.addRunArtifact(castleCompile(b));
    run.setName(b.fmt("castle {s}", .{id}));
    // Files are named from here, the one with the abort hook too.
    run.setCwd(b.path("."));
    run.addArg(b.fmt("extensions/{s}/main.ts", .{id}));
    for ([_][]const u8{ "sdk/assemblyscript", b.fmt("extensions/{s}", .{id}) }) |folder| {
        for (filesIn(b, folder)) |f| {
            if (std.mem.endsWith(u8, f, ".ts")) run.addFileInput(b.path(b.fmt("{s}/{s}", .{ folder, f })));
        }
    }
    run.addArgs(&.{ "-O", "--use", "abort=sdk/assemblyscript/graven/graven_abort", "-o" });
    return run.addOutputFileArg(b.fmt("{s}.wasm", .{id}));
}

/// The files in a directory of Graven's and those below, by path from
/// there, in order.
fn filesIn(b: *std.Build, path: []const u8) []const []const u8 {
    const io = b.graph.io;
    const sub = if (b.root.sub_path.len == 0) path else b.fmt("{s}/{s}", .{ b.root.sub_path, path });
    var dir = b.root.root_dir.handle.openDir(io, sub, .{ .iterate = true }) catch
        std.debug.panic("{s}: cannot be opened", .{path});
    defer dir.close(io);
    var walker = dir.walk(b.allocator) catch @panic("OOM");
    defer walker.deinit();
    var names: std.ArrayList([]const u8) = .empty;
    while (walker.next(io) catch |err| std.debug.panic("{s}: {t}", .{ path, err })) |e| {
        if (e.kind == .file) names.append(b.allocator, b.dupe(e.path)) catch @panic("OOM");
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lt);
    return names.items;
}

/// Castle without what runs Wasm, for the machine that builds.
fn castleCompile(b: *std.Build) *std.Build.Step.Compile {
    const S = struct {
        var made: ?*std.Build.Step.Compile = null;
    };
    if (S.made) |exe| return exe;
    const host = b.graph.host;
    const parser = b.createModule(.{ .root_source_file = b.path("lib/assemblyscript/root.zig"), .target = host, .optimize = .ReleaseSafe });
    const castle = b.createModule(.{ .root_source_file = b.path("lib/castle/root.zig"), .target = host, .optimize = .ReleaseSafe, .imports = &.{.{ .name = "graven_assemblyscript", .module = parser }} });
    S.made = b.addExecutable(.{ .name = "castle-compile", .root_module = b.createModule(.{
        .root_source_file = b.path("apps/castle/compile.zig"),
        .target = host,
        .optimize = .ReleaseSafe,
        .imports = &.{.{ .name = "graven_castle", .module = castle }},
    }) });
    return S.made.?;
}

/// The GUI's Wasm widgets (apps/gui/wasm_widgets.zig): WAMR, and the
/// sample module built for wasm32-freestanding and embedded.
fn addWasmWidgets(b: *std.Build, gui: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, zparades_occt: *std.Build.Module, topo: *std.Build.Module) void {
    const castle_wamr = b.modules.get("graven_castle_wamr").?;
    const wamr = castle_wamr.import_table.get("wamr").?;
    gui.addImport("wamr", wamr);
    gui.addImport("graven_castle_wamr", castle_wamr);
    // Geometry for extensions (bridge/occt/wasm_geom.zig), over the GUI's
    // OCCT side of the topology library.
    gui.addImport("wasm_geom", b.createModule(.{
        .root_source_file = b.path("bridge/occt/wasm_geom.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wamr", .module = wamr },
            .{ .name = "zparades", .module = topo },
            .{ .name = "zparades_occt", .module = zparades_occt },
        },
    }));
    // The built-in extensions, each a directory under extensions/ (its
    // source and its resources, packaged into one .wasm).
    for (builtin_extensions) |id| {
        const packed_wasm = packageExtension(b, id);
        gui.addAnonymousImport(b.fmt("ext_{s}", .{id}), .{ .root_source_file = packed_wasm });
        b.getInstallStep().dependOn(&b.addInstallFile(packed_wasm, b.fmt("extensions/{s}.zip", .{id})).step);
    }
}

/// Examples of extensions, to be installed in Graven like anyone's:
/// `zig build extensions` puts them, too, in zig-out/extensions.
const example_extensions = [_][]const u8{"gridfinity-as"};

/// The extensions Graven carries built in (directories under extensions/;
/// wasm_widgets.zig lists the same).
const builtin_extensions = [_][]const u8{ "colour-mixer", "gridfinity", "app-probe", "fasteners", "filaments" };

const toml = @import("lib/format/toml/toml.zig");

/// Extension `id` built and packed (the owner, 2026-12-07: extensions
/// are .zip files): its directory's `main.zig` compiled for
/// wasm32-freestanding, or its `main.ts` (AssemblyScript) by Castle, and `<id>.zip` made of its `extension.toml`, the
/// module under the file name its `[extension] module` gives, and each
/// resource the toml names under `[resources]` (apps/gui/ext_package.zig).
fn packageExtension(b: *std.Build, id: []const u8) std.Build.LazyPath {
    const dir_path = b.fmt("extensions/{s}", .{id});
    const wasm = if (isFile(b, b.fmt("{s}/main.ts", .{dir_path}))) assemblyScriptWasm(b, id) else zigWasm(b, id);
    const io = b.graph.io;
    const toml_path = b.fmt("{s}/extension.toml", .{dir_path});
    const sub = if (b.root.sub_path.len == 0) toml_path else b.fmt("{s}/{s}", .{ b.root.sub_path, toml_path });
    const text = b.root.root_dir.handle.readFileAlloc(io, sub, b.allocator, .limited(1 << 20)) catch
        std.debug.panic("{s}: cannot be read; every extension has one", .{toml_path});
    var diag: toml.Diagnostic = .{};
    const doc = toml.parse(b.allocator, text, &diag) catch
        std.debug.panic("{s}:{d}: {s}", .{ toml_path, diag.line, diag.message });
    if (doc.get("extension.id")) |v| {
        if (v != .string or !std.mem.eql(u8, v.string, id))
            std.debug.panic("{s}: extension.id must be \"{s}\", its directory's name", .{ toml_path, id });
    } else std.debug.panic("{s}: no extension.id", .{toml_path});

    const tool = b.addExecutable(.{
        .name = "ext-pack",
        .root_module = b.createModule(.{
            .root_source_file = b.path("apps/tools/ext_pack.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }),
    });
    tool.root_module.addAnonymousImport("ext_package", .{ .root_source_file = b.path("apps/gui/ext_package.zig") });
    const run = b.addRunArtifact(tool);
    const out = run.addOutputFileArg(b.fmt("{s}.zip", .{id}));
    run.addFileArg(b.path(toml_path));
    const module = doc.get("extension.module") orelse std.debug.panic("{s}: no extension.module (the module's file name in the zip)", .{toml_path});
    if (module != .string or !std.mem.endsWith(u8, module.string, ".wasm"))
        std.debug.panic("{s}: extension.module must name a .wasm file", .{toml_path});
    run.addArg(module.string);
    run.addFileArg(wasm);
    for (doc.entries.items) |e| if (std.mem.startsWith(u8, e.key, "resources.")) {
        if (e.value != .string) std.debug.panic("{s}: {s} must name a file", .{ toml_path, e.key });
    };
    // Every other file of its directory (its sources and extension.toml
    // apart), under its path there: its code loads what it wants of them
    // (graven_app `file`; the owner, 2026-12-11: an extension's code
    // directs the loading of its own resources).
    for (filesIn(b, dir_path)) |n| {
        if (std.mem.endsWith(u8, n, ".zig") or std.mem.endsWith(u8, n, ".ts") or std.mem.eql(u8, n, "extension.toml")) continue;
        // Entry names use "/" whatever the build machine's separator.
        const entry_name = b.allocator.dupe(u8, n) catch @panic("OOM");
        std.mem.replaceScalar(u8, entry_name, '\\', '/');
        run.addArg(entry_name);
        run.addFileArg(b.path(b.fmt("{s}/{s}", .{ dir_path, n })));
    }
    return out;
}
