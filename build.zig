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

    // Libraries, dependencies one way only: geom <- font <- glyphic <- layout.
    const testdata = b.createModule(.{ .root_source_file = b.path("lib/testdata/root.zig") });
    const geom = b.addModule("graven_geom", .{
        .root_source_file = b.path("lib/geom/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    // Topology over geom (Vertex, Edge, Wire, Face; backends: geom, later OCCT).
    const topo = b.addModule("graven_topo", .{
        .root_source_file = b.path("lib/topo/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_geom", .module = geom }},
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
    const constraint = b.addModule("graven_constraint", .{
        .root_source_file = b.path("lib/constraint/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_geom", .module = geom }},
    });
    // Parametric sketches: geometry held by constraints, solved together.
    const sketch = b.addModule("graven_sketch", .{
        .root_source_file = b.path("lib/sketch/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "graven_geom", .module = geom },
            .{ .name = "graven_topo", .module = topo },
            .{ .name = "graven_constraint", .module = constraint },
        },
    });

    // Keyboards: key positions (ISO 9995 grid) and layouts, where bindings
    // and cases of sorts resolve keys named by position or symbol.
    const keys = b.addModule("graven_keys", .{
        .root_source_file = b.path("lib/keys/root.zig"),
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
            .{ .name = "graven_sketch", .module = sketch },
            .{ .name = "graven_topo", .module = topo },
            .{ .name = "graven_constraint", .module = constraint },
            .{ .name = "graven_glyphic", .module = glyphic },
            .{ .name = "graven_keys", .module = keys },
        },
    });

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

    // Configuration: TOML files, shared and local.
    const config = b.addModule("graven_config", .{
        .root_source_file = b.path("lib/config/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Projects: the top level, a folder with its project file (metadata,
    // parts, files shipped and links to files fetched).
    const project = b.addModule("graven_project", .{
        .root_source_file = b.path("lib/project/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "graven_config", .module = config }},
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
            .{ .name = "graven_project", .module = project },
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
    // STEP files, 3D references), graven-fab and the bridge test link it.
    // By default the prebuilt release archive for the target, a package in
    // build.zig.zon named occt_<arch>_<os>_<abi> (scripts/package-occt.sh,
    // published by the OCCT prebuilt workflow), fetched on first use;
    //   -Docct=<prefix>   an install built with scripts/build-occt.sh instead
    //                     (the workflow's own check; a target with no
    //                     prebuilt yet, such as macOS).
    // The command-line tools (graven, graven-fonts) do not need it.
    const occt_prefix = b.option([]const u8, "occt", "OCCT install prefix, instead of the prebuilt archive for the target");
    const occt = resolveOcct(b, target, occt_prefix);

    // GUI editor: zig build gui (fetches DVUI and SDL3 on first use).
    const gui_step = b.step("gui", "Build and run the GUI editor");
    const gui_build_step = b.step("gui-build", "Build the GUI editor without running it");
    if (occt == .missing) {
        gui_step.dependOn(occt.missing);
        gui_build_step.dependOn(occt.missing);
    } else if (occt == .ok) {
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
                        .{ .name = "graven_project", .module = project },
                        .{ .name = "graven_fontsearch", .module = fontsearch },
                        .{ .name = "graven_fonts_local", .module = fonts_local },
                        .{ .name = "graven_fonts_folders", .module = fonts_folders },
                        .{ .name = "graven_richtext", .module = richtext },
                        .{ .name = "graven_glyphic", .module = glyphic },
                        .{ .name = "graven_platform", .module = platform },
                        .{ .name = "graven_keys", .module = keys },
                    },
                }),
            });
            // Its 3D views, STEP files and 3D references, through OCCT.
            const gui_occt = occtView3d(b, target, optimize, occt.ok, gui.root_module, layout, platform);
            gui.root_module.addImport("graven_occt3d", gui_occt.view3d);
            gui.root_module.addImport("graven_editor_fonts", editorFonts(b) orelse return);
            addWasmWidgets(b, gui.root_module, target, optimize, dep_optimize, gui_occt.shim, topo) orelse return;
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
    const gui_test_step = b.step("gui-test", "Drive the GUI headless: the examples made in it");
    // Only the GUI tests whose names hold this text (`-Dgui-filter=tabs`):
    // a change to the interface runs the tests about it.
    const gui_filter = b.option([]const u8, "gui-filter", "Run only the GUI tests whose names contain this");
    if (occt == .missing) {
        gui_test_step.dependOn(occt.missing);
    } else if (occt == .ok) {
        if (b.lazyDependency("dvui", .{ .target = target, .optimize = optimize, .backend = .testing })) |dvui_dep| {
            const t = b.addTest(.{ .filters = if (gui_filter) |f| b.dupeStrings(&.{f}) else &.{}, .root_module = b.createModule(.{
                .root_source_file = b.path("apps/gui/harness_test.zig"),
                .target = target,
                .optimize = optimize,
                .link_libc = true,
                .imports = &.{
                    .{ .name = "dvui", .module = dvui_dep.module("dvui_testing") },
                    .{ .name = "graven_layout", .module = layout },
                    .{ .name = "graven_config", .module = config },
                    .{ .name = "graven_project", .module = project },
                    .{ .name = "graven_fontsearch", .module = fontsearch },
                    .{ .name = "graven_fonts_local", .module = fonts_local },
                    .{ .name = "graven_fonts_folders", .module = fonts_folders },
                    .{ .name = "graven_richtext", .module = richtext },
                    .{ .name = "graven_glyphic", .module = glyphic },
                    .{ .name = "graven_platform", .module = platform },
                    .{ .name = "graven_keys", .module = keys },
                },
            }) });
            const t_occt = occtView3d(b, target, optimize, occt.ok, t.root_module, layout, platform);
            t.root_module.addImport("graven_occt3d", t_occt.view3d);
            t.root_module.addImport("graven_editor_fonts", editorFonts(b) orelse return);
            addWasmWidgets(b, t.root_module, target, optimize, optimize, t_occt.shim, topo) orelse return;
            const run = b.addRunArtifact(t);
            // From the repository's root: the examples and their fonts.
            run.setCwd(b.path("."));
            // A scratch config and font index; no message of the day.
            run.setEnvironmentVariable("GRAVEN_CONFIG_DIR", "/tmp/graven-gui-test/config");
            run.setEnvironmentVariable("GRAVEN_FONTS_INDEX", "/tmp/graven-gui-test/fonts-index.json");
            run.setEnvironmentVariable("GRAVEN_MOTD_URL", "none");
            gui_test_step.dependOn(&run.step);
        }
    }

    // Library tests.
    const test_step = b.step("test", "Run library tests");
    // Only the library tests whose names hold this text
    // (`-Dtest-filter=constraint`).
    const test_filter = b.option([]const u8, "test-filter", "Run only the library tests whose names contain this");
    const filters: []const []const u8 = if (test_filter) |f| b.dupeStrings(&.{f}) else &.{};
    for ([_]*std.Build.Module{ geom, topo, font, layout, config, project, fontsearch, richtext, constraint, sketch, fonts_local, fonts_folders, glyphic, platform }) |mod| {
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = mod })).step);
    }
    // The GUI's window-free logic (hot edges' timing).
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("apps/gui/dwell.zig"),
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

    // The OCCT bridge (OCCT resolved above): zig build occt-test, fab.
    const fab_mods: FabModules = .{ .layout = layout, .folders = fonts_folders, .platform = platform, .topo = topo };
    const occt_test_step = b.step("occt-test", "Build and run the OCCT bridge test");
    const fab_step = b.step("fab", "Build graven-fab (parts as solids, through OCCT)");
    switch (occt) {
        .ok => |o| addOcctBridge(b, target, optimize, o, fab_mods, occt_test_step, fab_step),
        .missing => |fail| {
            occt_test_step.dependOn(fail);
            fab_step.dependOn(fail);
        },
        .pending => {},
    }
}

/// OCCT for this build: linked, missing (a step that fails, saying why and
/// what to do), or pending (its package is being fetched: Zig runs the
/// build script again once it is).
const OcctFound = union(enum) { ok: Occt, missing: *std.Build.Step, pending };

fn resolveOcct(b: *std.Build, target: std.Build.ResolvedTarget, prefix: ?[]const u8) OcctFound {
    const occt: Occt = if (prefix) |p| .{ .prefix = p } else blk: {
        const t = target.result;
        const name = b.fmt("occt_{s}_{s}_{s}", .{ @tagName(t.cpu.arch), @tagName(t.os.tag), @tagName(t.abi) });
        for (b.available_deps) |d| if (std.mem.eql(u8, d[0], name)) {
            break :blk .{ .dep = b.lazyDependency(name, .{}) orelse return .pending };
        };
        return .{ .missing = &b.addFail(b.fmt(
            "OCCT: there is no prebuilt OCCT for this target yet (no {s} in build.zig.zon). " ++
                "Build one with scripts/build-occt.sh and pass -Docct=<its prefix>.",
            .{name},
        )).step };
    };
    // A build is tied to the zig that made it: its C++ is Zig's libc++.
    if (occt.manifest(b)) |text| {
        var lines = std.mem.tokenizeScalar(u8, text, '\n');
        while (lines.next()) |line| if (std.mem.startsWith(u8, line, "zig=")) {
            const built = std.mem.trim(u8, line["zig=".len..], " \r");
            const running = @import("builtin").zig_version_string;
            if (!std.mem.eql(u8, built, running))
                return .{ .missing = &b.addFail(b.fmt("OCCT was built with zig {s}, but this is zig {s}: rebuild it with scripts/build-occt.sh", .{ built, running })).step };
        };
    }
    return .{ .ok = occt };
}

/// The OCCT build to link: an install prefix, or the fetched release archive.
const Occt = union(enum) {
    prefix: []const u8,
    dep: *std.Build.Dependency,

    fn path(o: Occt, b: *std.Build, sub: []const u8) std.Build.LazyPath {
        return switch (o) {
            .prefix => |p| .{ .cwd_relative = b.fmt("{s}/{s}", .{ p, sub }) },
            .dep => |d| d.path(sub),
        };
    }

    /// Its MANIFEST (written by scripts/build-occt.sh), or null.
    fn manifest(o: Occt, b: *std.Build) ?[]const u8 {
        const io = b.graph.io;
        return switch (o) {
            .prefix => |p| std.Io.Dir.cwd().readFileAlloc(io, b.fmt("{s}/MANIFEST", .{p}), b.allocator, .limited(4096)) catch null,
            .dep => |d| blk: {
                const root = d.builder.root;
                const sub = if (root.sub_path.len == 0) "MANIFEST" else b.fmt("{s}/MANIFEST", .{root.sub_path});
                break :blk root.root_dir.handle.readFileAlloc(io, sub, b.allocator, .limited(4096)) catch null;
            },
        };
    }
};

/// Static OCCT toolkits needed for planar faces, XDE and STEP output.
const occt_toolkits = [_][]const u8{
    "TKDESTEP",   "TKXCAF", "TKVCAF",      "TKV3d",     "TKService",  "TKHLR",
    "TKMesh",     "TKCAF",  "TKLCAF",      "TKCDF",     "TKXSBase",   "TKDE",
    "TKBO",       "TKPrim", "TKShHealing", "TKTopAlgo", "TKGeomAlgo", "TKBRep",
    "TKGeomBase", "TKG3d",  "TKG2d",       "TKMath",    "TKernel",
};

/// The Graven modules graven-fab uses.
const FabModules = struct { layout: *std.Build.Module, folders: *std.Build.Module, platform: *std.Build.Module, topo: *std.Build.Module };

fn addOcctBridge(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, occt: Occt, mods: FabModules, test_step: *std.Build.Step, fab_step: *std.Build.Step) void {
    // Zig 0.17 has no @cImport: the shim header becomes a module here.
    const shim_h = b.addTranslateC(.{
        .root_source_file = b.path("bridge/occt/occt_shim.h"),
        .target = target,
        .optimize = optimize,
    });

    const shim = shim_h.createModule();

    // The bridge test.
    const test_mod = occtModule(b, target, optimize, occt, b.path("bridge/occt/test/main.zig"), shim);
    // lib/topo's OCCT backend.
    const occt_topo = b.createModule(.{
        .root_source_file = b.path("bridge/occt/topo.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "occt_shim", .module = shim },
            .{ .name = "graven_topo", .module = mods.topo },
        },
    });
    test_mod.addImport("occt_topo", occt_topo);
    test_mod.addImport("graven_topo", mods.topo);
    const exe = b.addExecutable(.{ .name = "occt-bridge-test", .root_module = test_mod });
    b.installArtifact(exe);
    test_step.dependOn(&b.addRunArtifact(exe).step);

    // The example extension (a Gridfinity bin generator) run headless
    // through Graven's geometry imports: zig build ext-test.
    if (wamrModule(b, target, optimize, optimize)) |wamr| {
        const geom_host = b.createModule(.{
            .root_source_file = b.path("bridge/occt/wasm_geom.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "wamr", .module = wamr },
                .{ .name = "occt_shim", .module = shim },
                .{ .name = "graven_topo", .module = mods.topo },
                .{ .name = "occt_topo", .module = occt_topo },
            },
        });
        const ext_mod = occtModule(b, target, optimize, occt, b.path("bridge/occt/test/ext_main.zig"), shim);
        ext_mod.addImport("wamr", wamr);
        ext_mod.addImport("wasm_geom", geom_host);
        ext_mod.addAnonymousImport("gridfinity_wasm", .{ .root_source_file = gridfinityWasm(b).getEmittedBin() });
        const ext_exe = b.addExecutable(.{ .name = "ext-test", .root_module = ext_mod });
        const ext_step = b.step("ext-test", "Run the Gridfinity extension headless through the geometry imports");
        ext_step.dependOn(&b.addRunArtifact(ext_exe).step);
    }

    // graven-fab: parts' fabrication plans built into solids.
    const fab = b.createModule(.{
        .root_source_file = b.path("bridge/occt/fab.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "occt_shim", .module = shim },
            .{ .name = "graven_layout", .module = mods.layout },
            .{ .name = "graven_platform", .module = mods.platform },
        },
    });
    const fab_mod = occtModule(b, target, optimize, occt, b.path("apps/fab/main.zig"), shim);
    fab_mod.addImport("occt_fab", fab);
    fab_mod.addImport("graven_layout", mods.layout);
    fab_mod.addImport("graven_fonts_folders", mods.folders);
    const fab_exe = b.addExecutable(.{ .name = "graven-fab", .root_module = fab_mod });
    const install_fab = b.addInstallArtifact(fab_exe, .{});
    fab_step.dependOn(&install_fab.step);
}

/// The GUI's 3D module through OCCT (bridge/occt/view3d.zig), with `gui`
/// (its root module) linking the shim and OCCT.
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

fn occtView3d(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, occt: Occt, gui: *std.Build.Module, layout: *std.Build.Module, platform: *std.Build.Module) struct { view3d: *std.Build.Module, shim: *std.Build.Module } {
    const shim = b.addTranslateC(.{
        .root_source_file = b.path("bridge/occt/occt_shim.h"),
        .target = target,
        .optimize = optimize,
    }).createModule();
    linkOcct(b, gui, occt);
    return .{ .shim = shim, .view3d = b.createModule(.{
        .root_source_file = b.path("bridge/occt/view3d.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "occt_shim", .module = shim },
            .{ .name = "graven_layout", .module = layout },
            .{ .name = "graven_platform", .module = platform },
        },
    }) };
}

/// `mod` linking the OCCT shim and OCCT's toolkits (C++), the same on every
/// target: static libraries in lib/, headers in include/opencascade
/// (scripts/build-occt.sh lays a Windows build out so too). The shim is
/// compiled with OCCT's own definitions: OCC_CONVERT_SIGNALS, which OCCT
/// sets for every non-MSVC build (without it the headers define
/// Standard_ErrorHandler::Callback inline, clashing with TKernel's at a
/// Windows link); OCCT_STATIC_BUILD, so its headers do not declare
/// dllimport on Windows; _USE_MATH_DEFINES for MinGW's M_PI; NOMINMAX.
/// OCCT's Windows code calls a few system libraries Linux has in libc.
fn linkOcct(b: *std.Build, mod: *std.Build.Module, occt: Occt) void {
    mod.link_libc = true;
    mod.link_libcpp = true;
    mod.addIncludePath(b.path("bridge/occt"));
    mod.addIncludePath(occt.path(b, "include/opencascade"));
    mod.addCSourceFile(.{ .file = b.path("bridge/occt/occt_shim.cpp"), .flags = &.{ "-std=c++17", "-DOCCT_STATIC_BUILD", "-DOCC_CONVERT_SIGNALS", "-D_USE_MATH_DEFINES", "-DNOMINMAX" } });
    for (occt_toolkits) |tk| mod.addObjectFile(occt.path(b, b.fmt("lib/lib{s}.a", .{tk})));
    if (mod.resolved_target.?.result.os.tag == .windows)
        for (occt_windows_libs) |lib| mod.linkSystemLibrary(lib, .{});
}

/// The Windows system libraries OCCT's toolkits call (adm/cmake/occt_csf.cmake).
const occt_windows_libs = [_][]const u8{ "advapi32", "user32", "gdi32", "shell32", "ws2_32", "psapi", "winmm", "ole32" };

/// A module rooted at `root` that links the OCCT shim and OCCT itself.
fn occtModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, occt: Occt, root: std.Build.LazyPath, shim: *std.Build.Module) *std.Build.Module {
    const mod = b.createModule(.{
        .root_source_file = root,
        .target = target,
        .optimize = optimize,
    });
    mod.addImport("occt_shim", shim);
    linkOcct(b, mod, occt);
    return mod;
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
    const defs = [_][2][]const u8{
        .{ "BH_MALLOC", "wasm_runtime_malloc" }, .{ "BH_FREE", "wasm_runtime_free" },
        .{ "WASM_ENABLE_INTERP", "1" },          .{ "WASM_ENABLE_FAST_INTERP", "0" },
        .{ "WASM_ENABLE_AOT", "0" },             .{ "WASM_ENABLE_LIBC_BUILTIN", "0" },
        .{ "WASM_ENABLE_LIBC_WASI", "0" },       .{ "WASM_ENABLE_BULK_MEMORY", "1" },
        .{ "WASM_ENABLE_REF_TYPES", "1" },       .{ "WASM_ENABLE_SIMD", "0" },
        .{ "WASM_ENABLE_SHARED_MEMORY", "0" },   .{ "WASM_ENABLE_MULTI_MODULE", "0" },
        .{ "WASM_ENABLE_MINI_LOADER", "0" },     .{ "WASM_ENABLE_SHRUNK_MEMORY", "1" },
        .{ "WASM_GLOBAL_HEAP_SIZE", "0" },
    };
    for (defs) |d| m.addCMacro(d[0], d[1]);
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
        "core/shared/mem-alloc/ems/ems_alloc.c",    "core/shared/mem-alloc/ems/ems_gc.c",
        "core/shared/mem-alloc/ems/ems_hmu.c",      "core/shared/mem-alloc/ems/ems_kfc.c",
        "core/shared/mem-alloc/mem_alloc.c",        "core/shared/utils/bh_assert.c",
        "core/shared/utils/bh_bitmap.c",            "core/shared/utils/bh_common.c",
        "core/shared/utils/bh_hashmap.c",           "core/shared/utils/bh_leb128.c",
        "core/shared/utils/bh_list.c",              "core/shared/utils/bh_log.c",
        "core/shared/utils/bh_queue.c",             "core/shared/utils/bh_vector.c",
        "core/shared/utils/runtime_timer.c",        "core/iwasm/common/wasm_application.c",
        "core/iwasm/common/wasm_blocking_op.c",     "core/iwasm/common/wasm_c_api.c",
        "core/iwasm/common/wasm_exec_env.c",        "core/iwasm/common/wasm_loader_common.c",
        "core/iwasm/common/wasm_memory.c",          "core/iwasm/common/wasm_native.c",
        "core/iwasm/common/wasm_runtime_common.c",  "core/iwasm/common/wasm_shared_memory.c",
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
            "core/shared/platform/common/posix/posix_blocking_op.c", "core/shared/platform/common/posix/posix_malloc.c",
            "core/shared/platform/common/posix/posix_memmap.c",      "core/shared/platform/common/posix/posix_sleep.c",
            "core/shared/platform/common/posix/posix_thread.c",      "core/shared/platform/common/posix/posix_time.c",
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
            "ASMJIT_STATIC", "ASMJIT_NO_DEPRECATED", "ASMJIT_NO_BUILDER",    "ASMJIT_NO_COMPILER",   "ASMJIT_NO_JIT",
            "ASMJIT_NO_LOGGING", "ASMJIT_NO_TEXT",   "ASMJIT_NO_VALIDATION", "ASMJIT_NO_INTROSPECTION", "ASMJIT_NO_INTRINSICS",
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
            "core/archtraits.cpp",   "core/assembler.cpp",     "core/builder.cpp",     "core/codeholder.cpp",
            "core/codewriter.cpp",   "core/compiler.cpp",      "core/constpool.cpp",   "core/cpuinfo.cpp",
            "core/emithelper.cpp",   "core/emitter.cpp",       "core/emitterutils.cpp", "core/environment.cpp",
            "core/errorhandler.cpp", "core/formatter.cpp",     "core/func.cpp",        "core/funcargscontext.cpp",
            "core/globals.cpp",      "core/inst.cpp",          "core/jitallocator.cpp", "core/jitruntime.cpp",
            "core/logger.cpp",       "core/operand.cpp",       "core/osutils.cpp",     "core/ralocal.cpp",
            "core/rapass.cpp",       "core/rastack.cpp",       "core/string.cpp",      "core/support.cpp",
            "core/target.cpp",       "core/type.cpp",          "core/virtmem.cpp",     "core/zone.cpp",
            "core/zonehash.cpp",     "core/zonelist.cpp",      "core/zonestack.cpp",   "core/zonetree.cpp",
            "core/zonevector.cpp",   "x86/x86assembler.cpp",   "x86/x86builder.cpp",   "x86/x86compiler.cpp",
            "x86/x86emithelper.cpp", "x86/x86formatter.cpp",   "x86/x86func.cpp",      "x86/x86instapi.cpp",
            "x86/x86instdb.cpp",     "x86/x86operand.cpp",     "x86/x86rapass.cpp",
        } });
    }
    // Its embedding API as a Zig module (Zig 0.17 has no @cImport).
    const api = b.addTranslateC(.{ .root_source_file = wamr_dep.path("core/iwasm/include/wasm_export.h"), .target = target, .optimize = optimize, .link_libc = true });
    const mod = api.createModule();
    mod.linkLibrary(lib);
    return mod;
}

/// The example extension, a Gridfinity bin generator, built for
/// wasm32-freestanding.
fn gridfinityWasm(b: *std.Build) *std.Build.Step.Compile {
    const exe = b.addExecutable(.{
        .name = "gridfinity",
        .root_module = b.createModule(.{
            .root_source_file = b.path("extensions/gridfinity/main.zig"),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }),
            .optimize = .ReleaseSmall,
        }),
    });
    exe.entry = .disabled;
    exe.rdynamic = true;
    exe.stack_size = 64 * 1024;
    return exe;
}

/// The GUI's Wasm widgets (apps/gui/wasm_widgets.zig): WAMR, and the
/// sample module built for wasm32-freestanding and embedded. Null while
/// WAMR's packages are being fetched.
fn addWasmWidgets(b: *std.Build, gui: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, dep_optimize: std.builtin.OptimizeMode, shim: *std.Build.Module, topo: *std.Build.Module) ?void {
    const wamr = wamrModule(b, target, optimize, dep_optimize) orelse return null;
    gui.addImport("wamr", wamr);
    // Geometry for extensions (bridge/occt/wasm_geom.zig), over the GUI's
    // own OCCT shim, and the example extension that uses it.
    const occt_topo = b.createModule(.{
        .root_source_file = b.path("bridge/occt/topo.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "occt_shim", .module = shim },
            .{ .name = "graven_topo", .module = topo },
        },
    });
    gui.addImport("wasm_geom", b.createModule(.{
        .root_source_file = b.path("bridge/occt/wasm_geom.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wamr", .module = wamr },
            .{ .name = "occt_shim", .module = shim },
            .{ .name = "graven_topo", .module = topo },
            .{ .name = "occt_topo", .module = occt_topo },
        },
    }));
    // The built-in extensions, each a directory under extensions/ (its
    // source and its resources, packaged into one .wasm).
    for (builtin_extensions) |id| {
        const packed_wasm = packageExtension(b, id);
        gui.addAnonymousImport(b.fmt("ext_{s}", .{id}), .{ .root_source_file = packed_wasm });
        b.getInstallStep().dependOn(&b.addInstallFile(packed_wasm, b.fmt("wasm/{s}.wasm", .{id})).step);
    }
}

/// The extensions Graven carries built in (directories under extensions/;
/// wasm_widgets.zig lists the same).
const builtin_extensions = [_][]const u8{ "colour-mixer", "gridfinity", "app-probe" };

const ext_package = @import("apps/gui/ext_package.zig");
const toml = @import("lib/config/toml.zig");

/// Extension `id` built and packaged (the owner, 2026-12-07): its
/// directory's `main.zig` compiled for wasm32-freestanding; its
/// `extension.toml` read (metadata, host interfaces and versions,
/// resources) and written into the module as JSON (`graven.manifest`),
/// then each resource it declares appended as a section of its own
/// (ext_package.zig).
fn packageExtension(b: *std.Build, id: []const u8) std.Build.LazyPath {
    const dir_path = b.fmt("extensions/{s}", .{id});
    const exe = b.addExecutable(.{
        .name = id,
        .root_module = b.createModule(.{
            .root_source_file = b.path(b.fmt("{s}/main.zig", .{dir_path})),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }),
            .optimize = .ReleaseSmall,
        }),
    });
    exe.entry = .disabled;
    exe.rdynamic = true;
    // A small module: 64 KiB of stack, memory as it needs.
    exe.stack_size = 64 * 1024;

    const io = b.graph.io;
    const toml_path = b.fmt("{s}/extension.toml", .{dir_path});
    const sub = if (b.root.sub_path.len == 0) toml_path else b.fmt("{s}/{s}", .{ b.root.sub_path, toml_path });
    const text = b.root.root_dir.handle.readFileAlloc(io, sub, b.allocator, .limited(1 << 20)) catch
        std.debug.panic("{s}: cannot be read; every extension has one", .{toml_path});
    var diag: toml.Diagnostic = .{};
    const doc = toml.parse(b.allocator, text, &diag) catch
        std.debug.panic("{s}:{d}: {s}", .{ toml_path, diag.line, diag.message });

    // The metadata as JSON, for the GUI (which reads it when built and
    // when an extension loads).
    var json: std.Io.Writer.Allocating = .init(b.allocator);
    var js: std.json.Stringify = .{ .writer = &json.writer, .options = .{ .whitespace = .indent_2 } };
    var resources: std.ArrayList(toml.Entry) = .empty;
    blk: {
        js.beginObject() catch break :blk;
        for (doc.entries.items) |e| if (std.mem.startsWith(u8, e.key, "extension.")) {
            js.objectField(e.key["extension.".len..]) catch break :blk;
            if (e.value == .string) js.write(e.value.string) catch break :blk else js.write(null) catch break :blk;
        };
        if (doc.get("extension.id")) |v| if (v != .string or !std.mem.eql(u8, v.string, id))
            std.debug.panic("{s}: extension.id must be \"{s}\", its directory's name", .{ toml_path, id });
        js.objectField("api") catch break :blk;
        js.beginObject() catch break :blk;
        for (doc.entries.items) |e| if (std.mem.startsWith(u8, e.key, "api.")) {
            if (e.value != .string) std.debug.panic("{s}: {s} must be a \"major.minor\" string", .{ toml_path, e.key });
            js.objectField(e.key["api.".len..]) catch break :blk;
            js.write(e.value.string) catch break :blk;
        };
        js.endObject() catch break :blk;
        js.objectField("resources") catch break :blk;
        js.beginArray() catch break :blk;
        for (doc.entries.items) |e| if (std.mem.startsWith(u8, e.key, "resources.")) {
            if (e.value != .string) std.debug.panic("{s}: {s} must name a file", .{ toml_path, e.key });
            resources.append(b.allocator, e) catch @panic("OOM");
            js.write(e.key["resources.".len..]) catch break :blk;
        };
        js.endArray() catch break :blk;
        js.endObject() catch break :blk;
    }
    const manifest = b.addWriteFiles().add("manifest.json", json.written());

    const tool = b.addExecutable(.{
        .name = "wasm-section",
        .root_module = b.createModule(.{
            .root_source_file = b.path("apps/tools/wasm_section.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }),
    });
    const run = b.addRunArtifact(tool);
    run.addFileArg(exe.getEmittedBin());
    const out = run.addOutputFileArg(b.fmt("{s}.wasm", .{id}));
    run.addArg("graven.manifest");
    run.addFileArg(manifest);
    for (resources.items) |e| {
        var buf: [256]u8 = undefined;
        run.addArg(b.dupe(ext_package.sectionFor(&buf, e.key["resources.".len..])));
        run.addFileArg(b.path(b.fmt("{s}/{s}", .{ dir_path, e.value.string })));
    }
    // Read when the build graph is made; an input of the packing step too.
    run.addFileInput(b.path(toml_path));
    return out;
}

