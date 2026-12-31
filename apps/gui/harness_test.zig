//! The GUI without a screen: Graven's own frames run under DVUI's testing
//! backend, its widgets found by their tags and driven as a person would
//! (move, click, type, keys). `zig build gui-test`.
//!
//! Tags (main.zig, "Tags"): a property row "<section heading>/<field>", a
//! button "<section heading>/<label>", a menu item "menu/<label>", a
//! Browser node "tree/<path>". Tiles and blanks are typed through the
//! Tiles case (`chooseCase`, `typeTile`).
//! A dropdown is chosen through `testing_api.choose` (its entries carry no
//! tags); everything else is clicked and typed.
//!
//! Each test starts Graven afresh with a scratch config (docked panes, no
//! user settings, no news fetched) in a window tall enough that no
//! property list needs scrolling.

const std = @import("std");
const dvui = @import("dvui");
const glyphic = @import("graven_glyphic");
const gui = @import("main.zig");

const api = gui.testing_api;
const layout = @import("graven_layout");
const process = layout.model.process;
const sheet_view = @import("sheet/root.zig");
const app_doc = @import("doc.zig");
const wasm_widgets = @import("wasm_widgets.zig");

const scratch = "/tmp/graven-gui-test";

/// The tests `zig build gui-test` runs (a test runs when its name holds
/// one of these): a few minutes' worth catching what breaks most, from
/// start to menus, buttons, picking, fields, the Browser, tabs and
/// sheets. `gui-test-all` runs every test; `-Dgui-filter=text` those
/// whose names hold `text` (chosen when run, so the test program is not
/// built again for each choice: Mnemopyx 2026-12-17, the suite too slow
/// to be useful whole).
const quick = [_][]const u8{
    "the start screen's M makes a new part",
    "every menu and submenu opens",
    "every button in the registry",
    "a text style made and set in the Browser",
    "a click on a key makes the key the context",
    "a field changes nothing while typed",
    "construction lines: made by a drag",
    "a window's tabs:",
    "My 3D printing filaments",
};

/// Whether test `fn_name` (`test.<its name>`) runs: `GRAVEN_GUI_FILTER`
/// (its text in the name; `*`: every test), else the quick set.
fn chosen(fn_name: []const u8) bool {
    const name = if (std.mem.startsWith(u8, fn_name, "test.")) fn_name[5..] else fn_name;
    if (std.c.getenv("GRAVEN_GUI_FILTER")) |f| {
        const want = std.mem.span(f);
        return std.mem.eql(u8, want, "*") or std.mem.indexOf(u8, name, want) != null;
    }
    for (quick) |q| if (std.mem.indexOf(u8, name, q) != null) return true;
    return false;
}

/// The panes pinned in, so clicks reach them without a hover bringing
/// them in first; developer mode on, so unfinished features are tested
/// too (maturity.zig); snapping to the grid on, so what is drawn lands on
/// round values.
const config =
    \\[view]
    \\grid_snap = true
    \\[tools]
    \\developer_mode = true
    \\[ui]
    \\menu_bar = true
    \\[panes]
    \\layout = "test"
    \\[panes.layouts.test.browser]
    \\mode = "pinned"
    \\size = 300
    \\[panes.layouts.test.tools]
    \\mode = "pinned"
    \\[panes.layouts.test.properties]
    \\mode = "pinned"
    \\size = 380
    \\
;

var threaded: std.Io.Threaded = undefined;

/// That the document is what its log makes; where it first is not, printed
/// (all of both in the scratch folder).
fn sameAsLog() !void {
    const a = std.heap.c_allocator;
    const h = api.history();
    var again = try h.replayed(a);
    defer again.deinit();
    // (How far objects reach, saved for Gravens that cannot draw them, is
    // measured on the canvas: not a part of either.)
    const hook = layout.Model.extent_hook;
    layout.Model.extent_hook = null;
    defer layout.Model.extent_hook = hook;
    var texts: [2]std.Io.Writer.Allocating = .{ .init(a), .init(a) };
    defer for (&texts) |*t| t.deinit();
    for (&texts, [_]*const layout.Model{ api.model(), &again }) |*t, m| try layout.native.dumpModel(a, &t.writer, m);
    const is = texts[0].written();
    const logged = texts[1].written();
    const at = std.mem.indexOfDiff(u8, is, logged) orelse return;
    // Whole, to look at.
    std.Io.Dir.cwd().writeFile(std.testing.io, .{ .sub_path = scratch ++ "/document.txt", .data = is }) catch {};
    std.Io.Dir.cwd().writeFile(std.testing.io, .{ .sub_path = scratch ++ "/as-logged.txt", .data = logged }) catch {};
    const from = at -| 200;
    std.debug.print("the document: …{s}\nas logged: …{s}\n", .{ is[from..@min(is.len, at + 200)], logged[from..@min(logged.len, at + 200)] });
    return error.NotAsLogged;
}

/// Graven started under the testing backend.
pub const Run = struct {
    t: dvui.testing,

    pub fn start(comptime src: std.builtin.SourceLocation) !Run {
        if (!chosen(src.fn_name)) return error.SkipZigTest;
        const io = std.testing.io;
        std.Io.Dir.cwd().createDirPath(io, scratch ++ "/config") catch {};
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = scratch ++ "/config/local.toml", .data = config });
        std.Io.Dir.cwd().deleteFile(io, scratch ++ "/config/shared.toml") catch {};
        // Graven's background work (the font index, the desktop) has its
        // own threads: an Io and allocator of the run's, not the test's.
        threaded = .init(std.heap.c_allocator, .{});
        const t = try dvui.testing.init(.{ .io = threaded.io(), .allocator = std.heap.c_allocator, .window_size = .{ .w = 1600, .h = 4000 } });
        try gui.dvui_app.initFn.?(t.window);
        // A preference an earlier test changed (the process's, not the
        // config's): each test starts from the default.
        api.setBoundaryMode(false);
        var r: Run = .{ .t = t };
        try r.frames(3);
        return r;
    }

    pub fn stop(r: *Run) void {
        // Every change is an action: the log makes the document again.
        // (An error logged fails the test.)
        if (api.partOpen() and !api.trying()) sameAsLog() catch |err|
            std.log.err("the document was changed by other than an action, which undo loses ({s})", .{@errorName(err)});
        if (gui.dvui_app.deinitFn) |f| f(r.t.window);
        r.t.deinit();
    }

    /// Runs `n` frames (Graven animates, so it may never settle).
    pub fn frames(_: *Run, n: usize) !void {
        for (0..n) |_| _ = try dvui.testing.step(gui.dvui_app.frameFn);
        // What a tool has under way on its lane, and then its result.
        var waited: usize = 0;
        while (api.toolBusy() and waited < 5000) : (waited += 1) {
            try std.testing.io.sleep(.fromMilliseconds(1), .awake);
            _ = try dvui.testing.step(gui.dvui_app.frameFn);
        }
    }

    /// Runs frames until the plans' files asked for are written.
    fn plansWritten(r: *Run) !void {
        try r.frames(2);
        for (0..12000) |_| {
            if (!api.writingPlanFiles()) return;
            try std.testing.io.sleep(.fromMilliseconds(10), .awake);
            _ = try dvui.testing.step(gui.dvui_app.frameFn);
        }
        return error.StillWriting;
    }

    /// The widget tagged `tag`, once it is laid out (a new one takes its
    /// size a frame or two after it first appears).
    fn rectOf(r: *Run, tag: []const u8) !dvui.Rect.Physical {
        // A Browser row inside closed nodes: opened down to it, as a person
        // would (the Browser opens nothing by itself).
        if (std.mem.startsWith(u8, tag, "tree/")) try r.openTreeTo(tag);
        // Laid out, and where it was a frame ago: settled.
        var last: ?dvui.Rect.Physical = null;
        for (0..30) |_| {
            if (dvui.tagGet(tag)) |d| if (d.visible and d.rect.w > 0 and d.rect.h > 0) {
                if (last) |l| if (std.meta.eql(l, d.rect)) return d.rect;
                last = d.rect;
            };
            try r.frames(1);
        }
        const d = dvui.tagGet(tag) orelse {
            std.debug.print("no tag \"{s}\"; tags with its first part:\n", .{tag});
            dumpTags(tag[0 .. std.mem.indexOfScalar(u8, tag, '/') orelse tag.len]);
            return error.TagNotFound;
        };
        if (!d.visible) {
            std.debug.print("tag \"{s}\" not visible: {any}\n", .{ tag, d.rect });
            api.describePanes();
            return error.WidgetNotVisible;
        }
        return d.rect;
    }

    /// The tag that starts with `prefix` (a node whose label goes on), once
    /// it is there.
    pub fn tagStarting(r: *Run, prefix: []const u8) ![]const u8 {
        for (0..20) |_| {
            var it = dvui.currentWindow().tags.map.iterator();
            while (it.next()) |e| if (std.mem.startsWith(u8, e.key_ptr.*, prefix)) return e.key_ptr.*;
            try r.frames(1);
        }
        std.debug.print("no tag starting \"{s}\"\n", .{prefix});
        return error.TagNotFound;
    }

    /// Clicks the middle of the widget tagged `tag`.
    /// Opens the Browser's nodes down to row `tag` (a `tree/` path), each
    /// by its chevron, where the row is not shown yet.
    pub fn openTreeTo(r: *Run, tag: []const u8) !void {
        const path = tag[0 .. std.mem.indexOfScalar(u8, tag, '#') orelse tag.len];
        try r.frames(1);
        if (dvui.tagGet(path) != null) return;
        var i: usize = "tree/".len;
        while (std.mem.indexOfScalarPos(u8, path, i, '/')) |slash| : (i = slash + 1) {
            const up = path[0..slash];
            const next_end = std.mem.indexOfScalarPos(u8, path, slash + 1, '/') orelse path.len;
            if (dvui.tagGet(path[0..next_end]) != null) continue;
            var buf: [512]u8 = undefined;
            const chevron = std.fmt.bufPrint(&buf, "{s}#open", .{up}) catch return;
            var tries: usize = 0;
            const d = while (tries < 10) : (tries += 1) {
                if (dvui.tagGet(chevron)) |d| if (d.visible) break d;
                try r.frames(1);
            } else return;
            try r.clickAt(.{ .x = d.rect.x + d.rect.w / 2, .y = d.rect.y + d.rect.h / 2 });
        }
    }

    pub fn click(r: *Run, tag: []const u8) !void {
        try r.clickIn(tag, 0.5, 0.5);
    }

    /// Clicks at `fx`, `fy` (0 to 1) across the widget tagged `tag`.
    pub fn clickIn(r: *Run, tag: []const u8, fx: f32, fy: f32) !void {
        const rect = try r.rectOf(tag);
        try r.clickAt(.{ .x = rect.x + rect.w * fx, .y = rect.y + rect.h * fy });
    }

    pub fn clickAt(r: *Run, p: dvui.Point.Physical) !void {
        const cw = dvui.currentWindow();
        _ = try cw.addEventMouseMotion(.{ .pt = p });
        try r.frames(1);
        _ = try cw.addEventMouseButton(.left, .press);
        try r.frames(1);
        _ = try cw.addEventMouseButton(.left, .release);
        try r.frames(2);
    }

    /// A double-click at `p`: both clicks well within the 400 ms a
    /// double-click allows, however slow the frames.
    pub fn doubleClickAt(r: *Run, p: dvui.Point.Physical) !void {
        const cw = dvui.currentWindow();
        _ = try cw.addEventMouseMotion(.{ .pt = p });
        try r.frames(1);
        for (0..2) |_| {
            _ = try cw.addEventMouseButton(.left, .press);
            try r.frames(1);
            _ = try cw.addEventMouseButton(.left, .release);
            try r.frames(1);
        }
        try r.frames(1);
    }

    /// Drags with the left button from `a` to `b`, in steps.
    pub fn drag(r: *Run, a: dvui.Point.Physical, b: dvui.Point.Physical) !void {
        const cw = dvui.currentWindow();
        _ = try cw.addEventMouseMotion(.{ .pt = a });
        try r.frames(1);
        _ = try cw.addEventMouseButton(.left, .press);
        try r.frames(1);
        for (1..9) |k| {
            const f: f32 = @as(f32, @floatFromInt(k)) / 8;
            _ = try cw.addEventMouseMotion(.{ .pt = .{ .x = a.x + (b.x - a.x) * f, .y = a.y + (b.y - a.y) * f } });
            try r.frames(1);
        }
        _ = try cw.addEventMouseButton(.left, .release);
        try r.frames(2);
    }

    /// Types `text` into the field of the property row tagged `tag`,
    /// replacing what it held, and leaves the field (which accepts it).
    pub fn set(r: *Run, tag: []const u8, text: []const u8) !void {
        try r.clickIn(tag, 0.8, 0.5);
        try dvui.testing.pressKey(.a, .lcontrol);
        try r.frames(1);
        // Typing replaces the selection; nothing typed, it is deleted.
        if (text.len == 0) try dvui.testing.pressKey(.backspace, .none) else try dvui.testing.writeText(text);
        try r.frames(1);
        // Fields take what is typed when it is accepted: the keyboard
        // leaves the field.
        api.leaveField();
        try r.frames(3);
    }

    // By name (decided 2026-11-20): objects by name path, UI elements by
    // id ("<section>.<key>", main.zig "Element ids"), each through the
    // path a person's input takes, without pointing.

    /// Makes the object at name path `path` the context.
    pub fn select(r: *Run, path: []const u8) !void {
        if (!api.select(path)) {
            std.debug.print("no object at \"{s}\"\n", .{path});
            return error.NoSuchObject;
        }
        try r.frames(2);
    }

    /// The flow cursor at item `index` of the flow of the track at `path`.
    pub fn cursor(r: *Run, path: []const u8, index: usize) !void {
        if (!api.cursor(path, index)) {
            std.debug.print("no track or flow at \"{s}\" (or not {d} items)\n", .{ path, index });
            return error.NoSuchObject;
        }
        try r.frames(2);
    }

    /// Whether the field with id `id` refuses `text` (said nowhere: the
    /// test runner counts what a test prints as a failure).
    pub fn refuses(r: *Run, id: []const u8, text: []const u8) !bool {
        api.setField(id, text);
        for (0..10) |_| {
            try r.frames(1);
            if (!api.fieldPending()) break;
        } else return error.NoSuchElement;
        const refused = api.fieldRefused();
        try r.frames(2);
        return refused;
    }

    /// The field with id `id` given `text`, as typed and accepted.
    pub fn field(r: *Run, id: []const u8, text: []const u8) !void {
        api.setField(id, text);
        for (0..10) |_| {
            try r.frames(1);
            if (!api.fieldPending()) break;
        } else {
            std.debug.print("no field \"{s}\"; ", .{id});
            dumpSection(id);
            return error.NoSuchElement;
        }
        if (api.fieldRefused()) {
            std.debug.print("field \"{s}\" refused \"{s}\"\n", .{ id, text });
            return error.Refused;
        }
        try r.frames(2);
    }

    /// The button, menu item, tool or checkbox with id `id` pressed.
    pub fn press(r: *Run, id: []const u8) !void {
        api.press(id);
        for (0..10) |_| {
            try r.frames(1);
            if (!api.pressPending()) break;
        } else {
            api.cancelPress();
            std.debug.print("nothing to press with id \"{s}\"; ", .{id});
            dumpSection(id);
            return error.NoSuchElement;
        }
        try r.frames(2);
    }

    /// The app's action named `name` run, as its menu item does.
    pub fn run(r: *Run, name: []const u8) !void {
        if (!api.run(name, 0)) return error.NoSuchAction;
        try r.frames(3);
    }

    /// The dropdown in the row tagged `tag` takes entry `label`.
    pub fn choose(r: *Run, tag: []const u8, label: []const u8) !void {
        api.choose(tag, label);
        try r.frames(3);
        if (api.choicePending()) {
            std.debug.print("dropdown \"{s}\": no entry \"{s}\" (or no such row)\n", .{ tag, label });
            return error.NoSuchChoice;
        }
    }

    /// Clicks at `p` with Ctrl held.
    pub fn ctrlClickAt(r: *Run, p: dvui.Point.Physical) !void {
        const cw = dvui.currentWindow();
        _ = try cw.addEventKey(.{ .code = .left_control, .mod = .lcontrol, .action = .down });
        try r.frames(1);
        try r.clickAt(p);
        _ = try cw.addEventKey(.{ .code = .left_control, .mod = .none, .action = .up });
        try r.frames(1);
    }

    pub fn key(r: *Run, code: dvui.enums.Key, mod: dvui.enums.Mod) !void {
        try dvui.testing.pressKey(code, mod);
        // The modifiers let go after the chord, as a hand does: a click
        // after Ctrl+\ is a plain click (dvui keeps the last key's
        // modifiers for mouse events).
        dvui.currentWindow().modifiers = .none;
        try r.frames(2);
    }
};

/// Prints this frame's tags that start with `prefix` (for writing tests).
/// The ids in the section of `id` (before its last "."), for a report.
fn dumpSection(id: []const u8) void {
    const dot = std.mem.lastIndexOfScalar(u8, id, '.') orelse id.len;
    std.debug.print("ids in \"{s}\":\n", .{id[0..dot]});
    dumpTags(id[0..dot]);
}

pub fn dumpTags(prefix: []const u8) void {
    var it = dvui.currentWindow().tags.map.iterator();
    while (it.next()) |e| if (std.mem.startsWith(u8, e.key_ptr.*, prefix)) std.debug.print("  {s}\n", .{e.key_ptr.*});
}

/// Prints this frame's tags that hold `part`.
pub fn dumpTagsWith(part: []const u8) void {
    var it = dvui.currentWindow().tags.map.iterator();
    while (it.next()) |e| if (std.mem.indexOf(u8, e.key_ptr.*, part) != null) std.debug.print("  {s}\n", .{e.key_ptr.*});
}

test "the start screen's M makes a new part in millimetres; C starts it with a canvas" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try std.testing.expectEqual(@as(usize, 1), api.model().spaces.items.len);
}

test "every menu and submenu opens with no duplicate widget id (DVUI logs one as an error, which fails the test)" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    for ([_][]const u8{ "menu.file", "menu.edit", "menu.text", "menu.view", "menu.tools", "menu.help" }) |top| {
        try r.click(top);
        try r.frames(2);
        try r.key(.escape, .none);
        try r.frames(1);
    }
    for ([_][]const u8{ "menu.view.zoom", "menu.view.views", "menu.view.grid-snap" }) |sub| {
        try r.click("menu.view");
        try r.frames(1);
        r.click(sub) catch |e| {
            std.debug.print("submenu {s}: {s}; ", .{ sub, @errorName(e) });
            return e;
        };
        try r.frames(2);
        try r.key(.escape, .none);
        try r.key(.escape, .none);
        try r.frames(1);
    }
}

test "the document's metadata set in Settings, Project; stamped on saving; carried into 3MF" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try r.run("settings.open");
    try r.frames(2);
    try r.click("settings.section#5");
    try r.frames(2);
    try r.field("settings.project.title", "Starward Estates tiles");
    try r.field("settings.project.authors", "Mnemopyx; A. Tester");
    try r.field("settings.project.licence", "CC-BY-4.0");
    try r.field("settings.project.keywords", "board game; tiles");
    const md = api.model().metadata;
    try std.testing.expectEqualStrings("Starward Estates tiles", md.title);
    try std.testing.expectEqual(@as(usize, 2), md.authors.len);
    try std.testing.expectEqualStrings("A. Tester", md.authors[1]);
    try std.testing.expectEqualStrings("CC-BY-4.0", md.licence);
    const path = "/tmp/graven-metadata-test.gnf";
    try saveAs(&r, path);
    const after = api.model().metadata;
    try std.testing.expect(after.created > 0 and after.modified >= after.created);
    try std.testing.expect(std.mem.startsWith(u8, after.application, "Graven "));
    const meta = try layout.produce.threemfMeta(std.testing.allocator, api.model());
    defer std.testing.allocator.free(meta.designer);
    defer std.testing.allocator.free(meta.creation_date);
    defer std.testing.allocator.free(meta.modification_date);
    try std.testing.expectEqualStrings("Mnemopyx; A. Tester", meta.designer);
}

test "a text style made and set in the Browser and its properties" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try r.select("Styles");
    try r.press("styles.add-a-style");
    const m = api.model();
    const sid = m.styles.items[m.styles.items.len - 1].id;
    try r.field("style.name", "legend");
    try r.field("style.cap-height", "2.6");
    try r.field("style.text-face-family", "Inter");
    try r.field("style.text-face-style", "Medium");
    const st = m.textStyle(sid);
    try std.testing.expectEqualStrings("legend", api.model().nameOf(st));
    try std.testing.expectApproxEqAbs(2.6, st.cap_height, 1e-9);
    try std.testing.expectEqualStrings("Inter", st.face("text").?.family);
    try std.testing.expectEqualStrings("Medium", st.face("text").?.style);
}

// Shared steps ----------------------------------------------------------------

/// The keyboard's key lengths, in the order the Tiles case puts them
/// on the digit keys (1 the first).
const key_widths = [_]f64{ 1, 1.25, 1.5, 1.75, 2, 2.25, 2.75, 6.25 };

/// Chooses case `name` at the flow cursor as a person does: Ctrl+Space,
/// its name typed, Enter.
fn chooseCase(r: *Run, name: []const u8) !void {
    try r.key(.space, .lcontrol);
    try dvui.testing.writeText(name);
    try r.frames(1);
    try r.key(.enter, .none);
}

/// A tile `w` u long typed at the cursor through the Tiles case: its digit.
fn typeTile(r: *Run, w: f64) !void {
    const i = std.mem.indexOfScalar(f64, &key_widths, w) orelse return error.NoSuchWidth;
    const digit = [1]u8{"1234567890"[i]};
    try dvui.testing.writeText(&digit);
    try r.frames(1);
}

/// A new canvas opens at 1:1 on its origin (the owner, 2026-12-07), which
/// puts the 0–200 mm these tests draw in partly off the canvas: the view
/// moved to show them.
fn wideView(r: *Run) !void {
    api.setView(100, 60, 3);
    try r.frames(2);
}

fn screen(p: struct { f64, f64 }) !dvui.Point.Physical {
    return api.toScreen(.{ .x = p[0], .y = p[1] }) orelse error.NoCanvas;
}

/// A panel drawn as the owner draws one (2026-12-02): a rectangle shape
/// dragged out on the canvas (Add shape, its kind from the ▾), then
/// promoted (P). Its default name is a panel's ("Panel1").
fn drawPanel(r: *Run, from: dvui.Point.Physical, to: dvui.Point.Physical) !void {
    try r.press("ribbon.drop.shape");
    try r.frames(2);
    try r.press("ribbon.shape.rectangle");
    try r.frames(2);
    try r.drag(from, to);
    try r.frames(2);
    try r.run("tool.promote-to-panel");
    try r.frames(2);
}

/// File › Save As… to `path`, as a person saves.
fn saveAs(r: *Run, path: []const u8) !void {
    std.Io.Dir.cwd().deleteFile(std.testing.io, path) catch {};
    try r.click("menu.file");
    try r.click("menu.file.save-as");
    try dvui.testing.pressKey(.a, .lcontrol);
    try r.frames(1);
    try dvui.testing.writeText(path);
    try r.frames(1);
    try r.key(.enter, .none);
    try r.frames(3);
    _ = try std.Io.Dir.cwd().statFile(std.testing.io, path, .{});
}

/// Panel `name` of `m` as 3MF (its fabrication layers), every legend in
/// `face`; null when it has no layers.
fn panel3mf(a: std.mem.Allocator, m: *layout.Model, name: []const u8, face: *layout.Face) !?[]u8 {
    const pi = for (m.panels.items, 0..) |p, i| {
        if (std.mem.eql(u8, m.nameOf(p), name)) break i;
    } else return error.NoSuchPanel;
    if (m.panels.items[pi].part.fab.layers.len == 0) return null;
    const faces = [_]*layout.Face{face};
    var labels: layout.Labels = .init(a, &faces);
    defer labels.deinit();
    var placed = try layout.solve(a, m, .{ .panel = pi }, &labels);
    defer placed.deinit();
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const ar = arena.allocator();
    const plan = try layout.fab.plan(ar, m, pi, &placed, &faces);
    const slabs = try layout.fab.slabs(ar, plan.steps, layout.produce.stair(m.processOf(pi)));
    const parts = try layout.threemf.orient(ar, try layout.threemf.parts(ar, slabs, m.exportTolerance(), .colours), .bottom);
    return try a.dupe(u8, try layout.threemf.package(ar, name, parts));
}

/// Panel `name` of `m` as SVG, every legend in `face`.
fn panelSvg(a: std.mem.Allocator, m: *layout.Model, name: []const u8, face: *layout.Face) ![]u8 {
    const pi = for (m.panels.items, 0..) |p, i| {
        if (std.mem.eql(u8, m.nameOf(p), name)) break i;
    } else return error.NoSuchPanel;
    const faces = [_]*layout.Face{face};
    var labels: layout.Labels = .init(a, &faces);
    defer labels.deinit();
    var placed = try layout.solve(a, m, .{ .panel = pi }, &labels);
    defer placed.deinit();
    return layout.output.panelSvg(a, &placed, &faces, .{});
}

test "styles: a tile's text slot takes any of forty" {
    var r = try Run.start(@src());
    defer r.stop();
    api.openNamed("hp15c");
    try r.frames(3);
    const m = api.model();
    var buf: [32]u8 = undefined;
    while (m.styles.items.len < 40) _ = try api.act(.addStyle, .{ m.freshName(&buf, .styles, "Style"), .{ .cap_height = 2 } });
    const last = m.styles.items[m.styles.items.len - 1];
    const p = for (m.prototypes.items) |p| {
        if (p.tracks.items.len > 0) break p;
    } else return error.NoSlots;
    // By ID: a text style has the prototype's name.
    app_doc.state.context = .{ .prototype = p.id };
    try r.frames(2);
    var tag: [96]u8 = undefined;
    const slot = try std.fmt.bufPrint(&tag, "prototype.slot.{s}.style", .{p.tracks.items[0].name});
    for (slot) |*c| c.* = std.ascii.toLower(c.*);
    try r.choose(slot, m.nameOf(last));
    try std.testing.expectEqual(last.id, layout.model.refId(p.tracks.items[0].style));
}

test "a process profile added from the built-ins, edited, its limits overridden and given back" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try r.select("Processes");
    try r.press("processes.builtin.generic-fdm-0-4-mm-nozzle");
    const m = api.model();
    try std.testing.expectEqual(@as(usize, 1), m.processes.items.len);
    const id = m.processes.items[0].id;
    try r.field("process.name", "Fine");
    try r.field("process.nozzle", "0.25");
    try r.field("process.line-width", "0.27");
    var p = m.processes.items[m.processIndex(id).?].profile;
    try std.testing.expectEqualStrings("Fine", p.name);
    try std.testing.expectEqual(0.27, p.limits().stroke.pass);
    try std.testing.expectEqual(@as(?process.Band, null), p.stroke);
    try r.field("process.stroke-passes-at", "0.3");
    p = m.processes.items[m.processIndex(id).?].profile;
    try std.testing.expectEqual(0.3, p.stroke.?.pass);
    try std.testing.expectEqual(0.125, p.stroke.?.fail);
    try r.press("process.use-the-limits-its-settings-give");
    p = m.processes.items[m.processIndex(id).?].profile;
    try std.testing.expectEqual(@as(?process.Band, null), p.stroke);
    // A second from the same built-in is numbered.
    try r.select("Processes");
    try r.press("processes.builtin.generic-fdm-0-4-mm-nozzle");
    try r.select("Processes");
    try r.press("processes.builtin.generic-fdm-0-4-mm-nozzle");
    try std.testing.expectEqualStrings("Generic FDM, 0.4 mm nozzle (2)", m.processes.items[2].profile.name);
    // Unused, it can go.

    try r.select("Processes.Fine");
    try r.press("process.remove-this-profile");
    try std.testing.expectEqual(@as(usize, 2), m.processes.items.len);
}

// Fabrication checks ---------------------------------------------------------------

test "a keyboard row's length: in u a formula, in mm a length" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "PC keyboard");
    const path = "\"PC keyboard (ANSI 104)\".Row1";
    try r.select(path);
    const at = api.model().resolve(path).?.region;
    const m = api.model();
    // Read from the file in u: a formula keeps it so.
    try std.testing.expect(layout.model.Model.trackSizeInU(m.trackSizeFormula(at.parent, at.region, "length").?) != null);
    // A number of u typed: the formula, its u the row's key pitch.
    try r.field("track.length", "16 u");
    try std.testing.expectEqualStrings("=16*u", m.trackSizeFormula(at.parent, at.region, "length").?);
    const row = m.regionsIn(at.parent)[at.region];
    try std.testing.expectApproxEqAbs(16 * row.pitchMm(), layout.model.measure.mmOf(row.length), 1e-9);
    // A length typed: kept as typed, the formula gone.
    try r.field("track.length", "12in");
    try std.testing.expect(m.trackSizeFormula(at.parent, at.region, "length") == null);
    const now = m.regionsIn(at.parent)[at.region].length;
    try std.testing.expectEqual(layout.gom_units.inch, now.unit);
    try std.testing.expectEqual(@as(f64, 12), now.v);
}

test "changes highlighted: a change lights what it changed, its undo too, and nothing beside it" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    api.highlight(true);
    defer api.highlight(false);
    try openExample(&r, "HP-15C keypad");
    const plate = api.model().panels.items[api.panelNamed("HP-15C plate").?].id;
    const keys = api.model().panels.items[api.panelNamed("HP-15C keys").?].id;
    // Opening it is no change to it.
    try std.testing.expect(!api.lit(plate) and !api.lit(keys));
    try r.select("\"HP-15C plate\"");
    try std.testing.expect(!api.lit(plate));
    try r.field("panel.fab.thickness", "2.2");
    try std.testing.expect(api.lit(plate) and !api.lit(keys));
    api.highlight(false);
    api.highlight(true);
    try r.run("edit.undo");
    try r.frames(2);
    try std.testing.expect(api.lit(plate) and !api.lit(keys));
}

test "the checks run when asked (C), as result layers; a panel checked alone; cleared" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "HP-15C keypad");
    // Nothing is checked until asked.
    try std.testing.expectEqual(@as(usize, 0), api.checkedPanels().len);
    // A click on empty canvas below the panels gives it the keyboard.
    try r.clickAt(api.toScreen(.{ .x = 60, .y = -15 }).?);
    try r.key(.c, .none);
    try r.frames(2);
    const checked = api.checkedPanels();
    try std.testing.expectEqual(@as(usize, 2), checked.len);
    const keys = api.panelNamed("HP-15C keys").?;
    const rep = api.checkReport(keys).?;
    // At the 0.2 mm profile, the small legends' strokes are marginal and
    // their superscripts fail; the simulation lays walls.
    try std.testing.expect(rep.count(.stroke, .marginal) > 0);
    try std.testing.expect(rep.count(.stroke, .fail) > 0);
    try std.testing.expect(rep.paths.len > 0);
    try std.testing.expectEqual(layout.check.Verdict.pass, rep.worst.get(.size));
    // The result layers, in the ribbon's Layers panel.
    try r.select("Canvas");
    try r.press("ribbon.layers");
    try r.frames(3);
    _ = try r.rectOf("checks.results.check-again");
    // Out of date once the document changes.
    try std.testing.expect(!api.checksOutOfDate());
    try r.select("\"HP-15C plate\"");
    try r.field("panel.fab.thickness", "2.2");
    try std.testing.expect(api.checksOutOfDate());
    // One panel, from its Fabrication.
    try r.press("panel.checks.check-this-panel");
    try r.frames(2);
    try std.testing.expectEqual(@as(usize, 1), api.checkedPanels().len);
    try std.testing.expect(!api.checksOutOfDate());
    try r.select("Canvas");
    if (!std.mem.eql(u8, api.dropOpen(), "layers")) try r.press("ribbon.layers");
    try r.frames(3);
    try r.press("checks.results.clear-results");
    try std.testing.expectEqual(@as(usize, 0), api.checkedPanels().len);
}

// Manufacturing plans ---------------------------------------------------------------

test "a manufacturing plan made in the GUI: parts of materials, operations in order, warnings, its view" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "HP-15C keypad");
    // Saved, so its exports go beside it.
    try saveAs(&r, scratch ++ "/hp15c-plans.gnf");
    const m = api.model();
    // The example's fabrication, upgraded: Plan 1, opened in its view.

    try r.select("Plans.Plan1");
    try r.press("plan.open-in-a-manufacturing-view");
    try r.frames(2);
    try std.testing.expectEqual(.manufacture, api.activeView().kind);
    try std.testing.expectEqual(@backingInt(m.plans.items[0].id), api.activeView().target);
    // A second plan: the plate black anodised aluminium, waterjet cut and
    // engraved.
    try r.select("Plans");
    try r.press("plans.add-a-plan");
    try std.testing.expectEqual(@as(usize, 2), m.plans.items.len);
    const id = m.plans.items[1].id;
    try r.choose("plan.part.hp-15c-plate", "Aluminium 5052, black anodised (library)");
    try r.choose("plan.part.hp-15c-keys", "PLA");
    try r.press("plan.add-an-operation");
    try r.choose("plan.operation.1.process", "Generic waterjet (built in)");
    // (A cutter takes the outline and the holes by itself.)
    try r.press("plan.add-an-operation");
    try r.choose("plan.operation.2.process", "Generic laser engraver (built in)");
    try r.press("plan.operation.2.hp-15c-plate-gold-legends");
    var pl = m.plans.items[m.planIndex(id).?];
    try std.testing.expectEqual(@as(usize, 2), pl.operations.len);
    try std.testing.expectEqual(@as(usize, 2), pl.operations[0].targets.len);
    // Engraving after the cut is flagged; the keys' layers are unmade.
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var after_cut = false;
    for (try layout.model.manufacture.warnings(arena.allocator(), m, pl.*)) |w| {
        if (w.kind == .mark_after_cut) after_cut = true;
    }
    try std.testing.expect(after_cut);
    // Engraved first: no longer flagged.
    try r.press("plan.operation.2.earlier");
    pl = m.plans.items[m.planIndex(id).?];
    try std.testing.expectEqualStrings("Operation2", pl.operations[0].name);
    for (try layout.model.manufacture.warnings(arena.allocator(), m, pl.*)) |w| {
        try std.testing.expect(w.kind != .mark_after_cut);
    }
    // Its plate cut from a sheet, whose size is the plan's: Letter holds it,
    // and one 60 mm wide does not (Mnemopyx, 2026-12-28).
    try r.choose("plan.sheet.aluminium-5052-black-anodised", "Letter");
    pl = m.plans.items[m.planIndex(id).?];
    try std.testing.expectEqual(@as(usize, 1), pl.stock.len);
    try std.testing.expectEqualStrings("Letter", layout.model.manufacture.stock_sizes[pl.stock[0].named().?].name);
    try std.testing.expectEqual(@as(usize, 0), api.planLimits(id));
    try r.field("plan.sheet-width.aluminium-5052-black-anodised", "60");
    try std.testing.expect(api.planLimits(id) > 0);
    try r.choose("plan.sheet.aluminium-5052-black-anodised", "Size not set");
    pl = m.plans.items[m.planIndex(id).?];
    try std.testing.expectEqual(@as(usize, 0), pl.stock.len);
    // The engraving's mark: the bare metal under the anodising.
    try std.testing.expectEqualStrings("bare aluminium", pl.operations[0].targets[0].colour.?.name);
    // Checked, operation by operation, each against its own process: the
    // engraving's passes in the bare metal, the waterjet's kerf round the
    // plate and inside its 39 holes.
    try r.press("plan.checks.check-this-plan");
    try r.frames(2);
    const oc = api.planChecks(id);
    try std.testing.expectEqual(@as(usize, 2), oc.len);
    for (oc) |c| switch (c.op) {
        0 => {
            try std.testing.expect(c.report.paths.len > 0);
            try std.testing.expectEqualStrings("bare aluminium", c.report.paths[0].colour.name);
            try std.testing.expectEqualStrings("Generic laser engraver", c.report.profile.?.name);
        },
        1 => {
            try std.testing.expectEqual(@as(usize, 40), c.report.paths.len);
            try std.testing.expectEqual(0.9, c.report.paths[0].width);
        },
        else => return error.TestUnexpectedResult,
    };
    _ = try r.rectOf("plan.checks.findings");
    try r.select("Plans.Plan2");
    try r.press("plan.open-in-a-manufacturing-view");
    try r.frames(2);
    try std.testing.expectEqual(.manufacture, api.activeView().kind);
    // Its 3D viewport opened beside (3), through OCCT (every build has it).
    try r.run("view.depth");
    try r.frames(2);
    try std.testing.expect(api.view3dOn());
    // Back through its operations to the stock, and on again, by its keys
    // and by a step itself (Mnemopyx, 2026-12-28).
    const v = api.activeIndex();
    try std.testing.expectEqual(null, api.planStep(v));
    for ([_]usize{ 2, 1, 0, 0 }) |want| {
        try r.press("plan.step-back");
        try std.testing.expectEqual(want, api.planStep(v));
    }
    try r.press("plan.step-on");
    try std.testing.expectEqual(1, api.planStep(v));
    try r.press("plan.step.finished");
    try std.testing.expectEqual(null, api.planStep(v));
    // Plan 1 stays the one exported.
    try std.testing.expectEqual(m.plans.items[0].id, layout.model.refId(m.active_plan));
    try saveAs(&r, scratch ++ "/hp15c-plans.gnf");
    // Each plan writes its own files into the project's exports/ folder
    // (the owner, 2026-12-04): Plan 2 a drawing for each operation on the
    // plate (it prints nothing); Plan 1 a 3MF for each part.
    const io = std.testing.io;
    var dir_buf: [512]u8 = undefined;
    const ex = try std.fmt.bufPrint(&dir_buf, "{s}/hp15c-plans ", .{scratch});
    var pb: [640]u8 = undefined;
    const P = struct {
        fn at(b: []u8, base: []const u8, rest: []const u8) []const u8 {
            return std.fmt.bufPrint(b, "{s}{s}", .{ base, rest }) catch unreachable;
        }
    };
    std.Io.Dir.cwd().deleteTree(io, P.at(&pb, ex, "Plan2")) catch {};
    try r.select("Plans.Plan2");
    try r.press("plan.write-files-for-this-plan");
    try r.plansWritten();
    var buf: [64]u8 = undefined;
    const cut = try std.Io.Dir.cwd().readFile(io, P.at(&pb, ex, "Plan2/HP-15C plate 2 Operation1.svg"), &buf);
    try std.testing.expect(std.mem.startsWith(u8, cut, "<svg"));
    _ = try std.Io.Dir.cwd().statFile(io, P.at(&pb, ex, "Plan2/HP-15C plate 1 Operation2.svg"), .{});
    try std.testing.expectError(error.FileNotFound, std.Io.Dir.cwd().statFile(io, P.at(&pb, ex, "Plan2/HP-15C keys.3mf"), .{}));
    try r.select("Plans.Plan1");
    try r.press("plan.write-files-for-this-plan");
    try r.plansWritten();
    _ = try std.Io.Dir.cwd().statFile(io, P.at(&pb, ex, "Plan1/HP-15C keys.3mf"), .{});
    _ = try std.Io.Dir.cwd().statFile(io, P.at(&pb, ex, "Plan1/HP-15C plate.3mf"), .{});
}

test "a plan's finish: a whole part, a face clicked in 3D and a drawn area, in its 3MF, saved, and taken back" {
    var r = try Run.start(@src());
    defer r.stop();
    const io = std.testing.io;
    const M = layout.model;
    const mm = M.measure.mm;
    const dir = scratch ++ "/finishes";
    std.Io.Dir.cwd().deleteTree(io, dir) catch {};
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try saveAs(&r, dir ++ "/part.gnf");
    // A plate with a hole, and a circle drawn on its top.
    const outline = try api.act(.newSketch, .{});
    _ = try api.act(.editSketch, .{ outline, .{ .round_rect = .{ .variant = .corners, .b = .{ .x0 = 0, .y0 = 0, .x1 = 60, .y1 = 36 }, .r = 6 } } });
    _ = try api.act(.insertSketchPanel, .{ 0, outline, .{ .x = 0, .y = 0 } });
    const m = api.model();
    const holes = try api.act(.newSketch, .{});
    _ = try api.act(.editSketch, .{ holes, .{ .circle = .{ .c = .{ .x = 47, .y = 18 }, .r = 6 } } });
    const area = try api.act(.addSketchSpace, .{"Badge"});
    _ = try api.act(.editSketch, .{ area, .{ .circle = .{ .c = .{ .x = 21, .y = 18 }, .r = 11 } } });
    const grey: M.FabOp = .{ .add = .{ .name = "grey", .color = .hex("#8a8f98") } };
    const layers = [_]M.FabLayer{
        .{ .name = "Pad", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = mm(8), .op = grey },
        .{ .name = "Hole", .source = .{ .sketch = m.refFor(M.SketchItem, m.sketches.items[holes].id) }, .op = .subtract },
    };
    try api.act(.setPanelFab, .{ 0, M.Fab{ .thickness = M.lengthMm(8), .layers = &layers } });
    const pid = m.panels.items[0].id;
    try api.act(.setSketchSupport, .{ area, M.SketchSupport{ .panel = m.refFor(M.Face, pid), .face = .{ .top = true } } });
    try r.frames(2);
    try r.run("file.new-plan");
    try r.frames(3);
    const id = m.plans.items[0].id;
    const name = try layout.produce.safe(std.testing.allocator, m.nameOf(m.panels.items[0]));
    defer std.testing.allocator.free(name);
    const b = for (0..2000) |_| {
        if (api.planBox(id)) |x| break x;
        try io.sleep(.fromMilliseconds(5), .awake);
        try r.frames(1);
    } else return error.NotBuilt;
    // The whole of it, by its operation's rows.
    var kb: [96]u8 = undefined;
    const part = try r.tagStarting("plan.finish-sides.");
    const key = try std.testing.allocator.dupe(u8, part["plan.finish-sides.".len..]);
    defer std.testing.allocator.free(key);
    try r.choose(part, "Fuzzy");
    try r.choose(try std.fmt.bufPrint(&kb, "plan.finish-fuzz.{s}", .{key}), "Its own");
    try r.field(try std.fmt.bufPrint(&kb, "plan.finish-fuzz-depth.{s}", .{key}), "0.4");
    try std.testing.expectEqual(.fuzzy, m.plans.items[0].parts[0].finish.look.sides);
    // The front, clicked: smooth.
    const front = [3]f64{ b[0][0] + 30, b[0][1], 4 };
    api.turn3d(0.35, 1.0);
    try r.frames(2);
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = api.toScreen3d(front) });
    try r.frames(1);
    try r.clickAt(api.toScreen3d(front));
    try r.choose(try std.fmt.bufPrint(&kb, "plan.finish-sides.{s}", .{key}), "Smooth");
    try std.testing.expectEqual(1, m.plans.items[0].parts[0].finish.spots.len);
    try std.testing.expectApproxEqAbs(@as(f64, -1), m.plans.items[0].parts[0].finish.spots[0].where.face.normal[1], 1e-6);
    // Clicked again it is the same one.
    try r.clickAt(api.toScreen3d(.{ front[0] - 10, front[1], 6 }));
    try r.choose(try std.fmt.bufPrint(&kb, "plan.finish-sides.{s}", .{key}), "Fuzzy");
    try std.testing.expectEqual(1, m.plans.items[0].parts[0].finish.spots.len);
    try r.choose(try std.fmt.bufPrint(&kb, "plan.finish-sides.{s}", .{key}), "Smooth");
    // The circle, by name.
    try r.select("Plans.Plan1");
    try r.choose(try std.fmt.bufPrint(&kb, "plan.finish-area.{s}", .{key}), "Badge");
    try r.choose(try std.fmt.bufPrint(&kb, "plan.finish-ironing.{s}-area-badge", .{key}), "Ironed");
    try std.testing.expectEqual(2, m.plans.items[0].parts[0].finish.spots.len);
    try std.testing.expectEqual(.top, m.plans.items[0].parts[0].finish.spots[1].look.ironing);
    // Its file says all of it, in Bambu Studio's words.
    try r.press("plan.write-files-for-this-plan");
    try r.plansWritten();
    var pb: [256]u8 = undefined;
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, try std.fmt.bufPrint(&pb, dir ++ "/part Plan1/{s}.3mf", .{name}), std.testing.allocator, .limited(64 << 20));
    defer std.testing.allocator.free(bytes);
    for ([_][]const u8{ "paint_fuzzy_skin=\"4\"", "key=\"fuzzy_skin\" value=\"none\"", "key=\"fuzzy_skin_thickness\" value=\"0.400\"", "modifier_part", "key=\"ironing_type\" value=\"top\"" }) |s|
        try std.testing.expect(std.mem.indexOf(u8, bytes, s) != null);
    try r.run("file.save");
    try r.frames(3);
    // Turned over, the circle lies on the bed, and that is said; its sketch
    // moved off the part, it is gone. Each until it is mended.
    const wait = struct {
        fn for_(run: *Run, plan: M.ObjectId, kind: ?@FieldType(M.manufacture.Warning, "kind")) !void {
            for (0..2000) |_| {
                const ws = api.lostFinishes(plan);
                if (if (kind) |k| ws.len == 1 and ws[0].kind == k else ws.len == 0) return;
                try std.testing.io.sleep(.fromMilliseconds(5), .awake);
                try run.frames(1);
            }
            return error.NotAsExpected;
        }
    }.for_;
    try wait(&r, id, null);
    const problems = api.problemCount();
    try r.choose(try r.tagStarting("plan.part-bed."), "Its top");
    try wait(&r, id, .finish_down);
    try std.testing.expectEqual(problems + 1, api.problemCount());
    try r.run("edit.undo");
    try wait(&r, id, null);
    try std.testing.expectEqual(problems, api.problemCount());
    const on_top = m.sketches.items[area].support;
    try api.act(.setSketchSupport, .{ area, .{} });
    try wait(&r, id, .finish_gone);
    try api.act(.setSketchSupport, .{ area, on_top });
    try wait(&r, id, null);
    // Taken off again; the rest stay.
    try r.press(try std.fmt.bufPrint(&kb, "plan.finish-remove.{s}-face-1-front-side", .{key}));
    try std.testing.expectEqual(1, m.plans.items[0].parts[0].finish.spots.len);
    try std.testing.expect(m.plans.items[0].parts[0].finish.spots[0].where == .area);
}

// Known bugs, kept fixed --------------------------------------------------------

/// Opens an example from the File menu (an untitled copy).
fn openExample(r: *Run, label: []const u8) !void {
    var b: [64]u8 = undefined;
    try r.click("menu.file");
    _ = &b;
    try r.click(if (std.mem.eql(u8, label, "PC keyboard")) "menu.file.example-pc-keyboard" else "menu.file.example-hp15c");
    try r.frames(5);
}

test "a click on a key makes the key the context, its properties shown; after a Ctrl-click, Tab leaves the keyboard with the canvas" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "PC keyboard");
    try r.clickAt(api.tileCenter("K2").?);
    try std.testing.expectEqualStrings("tile", api.contextName());
    // Likewise with its panel chosen in the Browser first.
    try r.click("tree/Untitled/Canvas, mm/PC keyboard (ANSI 104)");
    try r.clickAt(api.tileCenter("K3").?);
    try std.testing.expectEqualStrings("tile", api.contextName());
    _ = try r.rectOf("tile.gap-before");
    // And after the flow cursor has been in its track, then the track and
    // the panel chosen in the Browser (as when keys are filled in).
    try r.click("tree/Untitled/Canvas, mm/PC keyboard (ANSI 104)/Row2");
    try r.clickAt(try screen(.{ 400, 100 }));
    try r.click("tree/Untitled/Canvas, mm/PC keyboard (ANSI 104)/Row2");
    try r.click("tree/Untitled/Canvas, mm/PC keyboard (ANSI 104)");
    try r.clickAt(api.tileCenter("K4").?);
    try std.testing.expectEqualStrings("tile", api.contextName());
    {
        try r.key(.escape, .none);
        // Ctrl-click on a key: the container there selected (as Shift-click
        // does; the edge hunt Ctrl-click once started is gone, Tab taken
        // with nothing to hunt to).
        try r.ctrlClickAt(api.tileCenter("K2").?);
        try std.testing.expect(api.selectionCount() > 0);
        try std.testing.expect(api.canvasHasKeyboard());
        for (0..3) |_| {
            try r.key(.tab, .none);
            try std.testing.expect(api.canvasHasKeyboard());
        }
        // Esc still reaches the selection.
        try r.key(.escape, .none);
        try std.testing.expectEqual(0, api.selectionCount());
    }
}

test "a region's rows made into tracks, one a row: the panel the same; a track removed and put back" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try r.select("Canvas");
    try drawPanel(&r, try screen(.{ 10, 10 }), try screen(.{ 160, 90 }));
    try r.select("Panel1");
    // Two rows of keys in a region: three, a line break, two.
    try r.run("tool.layout-column-of-rows");
    try r.drag(try screen(.{ 15, 85 }), try screen(.{ 120, 45 }));
    try r.field("track.length", "5");
    try r.field("track.depth", "2");
    try chooseCase(&r, "Tiles");
    for (0..5) |k| {
        if (k == 3) try r.key(.enter, .lshift);
        try typeTile(&r, 1);
    }
    try chooseCase(&r, "Text");
    try r.frames(3);
    const a = std.heap.c_allocator;
    const font = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "examples/fonts/Inter-Medium.otf", a, .limited(64 << 20));
    defer a.free(font);
    const face = try layout.Face.init(a, font, 0);
    defer face.deinit();
    const before = try panelSvg(a, api.model(), "Panel1", face);
    defer a.free(before);

    try r.select("Panel1.Column1");
    try r.press("track.make-tracks");
    try r.frames(3);
    const m = api.model();
    const pi = for (m.panels.items, 0..) |p, k| {
        if (std.mem.eql(u8, api.model().nameOf(p), "Panel1")) break k;
    } else return error.TestUnexpectedResult;
    const regions = m.panels.items[pi].content.regions.items;
    try std.testing.expectEqual(2, regions.len);
    for (regions) |t| try std.testing.expectEqual(layout.model.TileRegion.Kind.track, t.kind);
    try std.testing.expectEqual(m.trackFlow(.{ .panel = pi }, 0).?.id, m.trackFlow(.{ .panel = pi }, 1).?.id);
    const after = try panelSvg(a, m, "Panel1", face);
    defer a.free(after);
    try std.testing.expectEqualStrings(before, after);
    // The second track removed (its keys with it), and put back by undo.
    try r.select("Panel1.Column2");
    _ = try r.rectOf("track.direction");
    try r.press("track.remove");
    try r.frames(3);
    try std.testing.expectEqual(1, api.model().panels.items[pi].content.regions.items.len);
    try r.key(.z, .lcontrol);
    try r.frames(3);
    try std.testing.expectEqual(2, api.model().panels.items[pi].content.regions.items.len);
    const again = try panelSvg(a, api.model(), "Panel1", face);
    defer a.free(again);
    try std.testing.expectEqualStrings(before, again);
}

// Fields: nothing changes while typed; accepted on leaving or Enter -----------

fn panelNamed(name: []const u8) ?usize {
    for (api.model().panels.items, 0..) |p, k| if (std.mem.eql(u8, api.model().nameOf(p), name)) return k;
    return null;
}

fn typeInto(r: *Run, tag: []const u8, text: []const u8) !void {
    try r.clickIn(tag, 0.8, 0.5);
    try dvui.testing.pressKey(.a, .lcontrol);
    try r.frames(1);
    try dvui.testing.writeText(text);
    try r.frames(2);
}

test "the log: what is said collects, a repeat counted; the checks' counts noted as they change; Clear empties it" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try r.frames(3);
    const before = api.logEntries().len;
    // Nothing to undo, twice: one message, counted twice.
    try r.key(.z, .lcontrol);
    try r.frames(2);
    try r.key(.z, .lcontrol);
    try r.frames(2);
    var e = api.logEntries();
    try std.testing.expectEqual(before + 1, e.len);
    try std.testing.expectEqualStrings("Nothing to undo.", e[e.len - 1].text);
    try std.testing.expectEqual(@as(u32, 2), e[e.len - 1].count);
    // A panel with a track, then the panel made narrower than its track:
    // the track reaches past its outline, a warning in the log.
    try r.click("tree/Untitled/Canvas, mm");
    try drawPanel(&r, try screen(.{ 10, 10 }), try screen(.{ 80, 50 }));
    try r.click("tree/Untitled/Canvas, mm/Panel1");
    try r.run("tool.layout-single-track");
    try r.drag(try screen(.{ 15, 20 }), try screen(.{ 75, 21 }));
    try r.frames(3);
    try r.click("tree/Untitled/Canvas, mm/Panel1");
    try r.field("panel.shape.w", "30");
    try r.frames(4);
    e = api.logEntries();
    var warned = false;
    for (e) |x| if (x.level == .warning and std.mem.indexOf(u8, x.text, "past their panel's outline") != null) {
        warned = true;
    };
    if (!warned) for (e) |x| std.debug.print("log: {s} {s}\n", .{ @tagName(x.level), x.text });
    try std.testing.expect(warned);
    api.showLog(true);
    try r.frames(3);
    try r.press("log.clear");
    try r.frames(2);
    try std.testing.expectEqual(@as(usize, 0), api.logEntries().len);
}

test "a style's font not installed is a problem: logged once, its fixes offered; the first opens the Fonts window on the style" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try r.frames(3);
    const m = api.model();
    const st = try api.act(.addStyle, .{ "Missing", .{ .cap_height = 3 } });
    try api.act(.setStyleFace, .{ st, "text", .{ .family = "Nowhere Sans", .style = "Regular" } });
    m.revision += 1;
    try r.frames(4);
    try std.testing.expectEqual(@as(usize, 1), api.problemCount());
    var logged: usize = 0;
    for (api.logEntries()) |e| if (e.problem != 0 and std.mem.indexOf(u8, e.text, "Nowhere Sans") != null) {
        logged += 1;
    };
    try std.testing.expectEqual(@as(usize, 1), logged);
    // Found again after another change: not logged again.
    m.revision += 1;
    try r.frames(3);
    logged = 0;
    for (api.logEntries()) |e| if (e.problem != 0) {
        logged += 1;
    };
    try std.testing.expectEqual(@as(usize, 1), logged);
    api.openProblem(0);
    try r.frames(2);
    try r.press("problem.fix.0");
    try r.frames(2);
    try std.testing.expect(api.fontsWindowOpen());
}

test "a field changes nothing while typed; leaving it, Enter or a click elsewhere accepts, one undo step each; what it cannot take, or Esc, puts it back" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try r.click("tree/Untitled/Canvas, mm");
    try drawPanel(&r, try screen(.{ 10, 10 }), try screen(.{ 80, 50 }));
    try r.click("tree/Untitled/Canvas, mm/Panel1");
    const steps = api.undoSteps();
    try typeInto(&r, "panel.name", "Front");
    // Typed, not yet accepted: the model is as it was.
    try std.testing.expect(panelNamed("Panel1") != null);
    try std.testing.expectEqual(steps, api.undoSteps());
    api.leaveField();
    try r.frames(3);
    try std.testing.expect(panelNamed("Front") != null);
    try std.testing.expectEqual(steps + 1, api.undoSteps());
    // Enter accepts too, as a step of its own.
    try typeInto(&r, "panel.name", "Back");
    try r.key(.enter, .none);
    try r.frames(3);
    try std.testing.expect(panelNamed("Back") != null);
    try std.testing.expectEqual(steps + 2, api.undoSteps());
    try r.key(.z, .lcontrol);
    try r.frames(3);
    try std.testing.expect(panelNamed("Front") != null);
    {
        const pi = panelNamed("Front").?;
        const w = api.model().panels.items[pi].wMm();
        // Not a number: refused, the width as it was.
        try typeInto(&r, "panel.shape.w", "wide");
        api.leaveField();
        try r.frames(3);
        try std.testing.expectEqual(w, api.model().panels.items[pi].wMm());
        try std.testing.expect(std.mem.indexOf(u8, api.statusText(), "not a number") != null);
        // Esc: back, nothing changed.
        try typeInto(&r, "panel.shape.w", "120");
        try r.key(.escape, .none);
        try r.frames(3);
        // Left after Esc: still nothing to take.
        api.leaveField();
        try r.frames(3);
        try std.testing.expectEqual(w, api.model().panels.items[pi].wMm());
        // An empty name is not a name.
        try typeInto(&r, "panel.name", "");
        try dvui.testing.pressKey(.backspace, .none);
        api.leaveField();
        try r.frames(3);
        try std.testing.expect(panelNamed("Front") != null);
    }
    {
        try typeInto(&r, "panel.name", "Side");
        // A click on another node of the Browser: the name is taken, and the
        // node chosen.
        try r.click("tree/Untitled/Definitions/Text styles");
        try r.frames(3);
        try std.testing.expect(panelNamed("Side") != null);
        try std.testing.expectEqualStrings("styles", api.contextName());
    }
}

test "a measurement keeps its own unit: typed with one, picked from its pop-up, the value converted; relative forms add to it; a panel's thickness, and an angle typed as π/2, likewise" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "HP-15C keypad");
    try r.select("\"HP-15C plate\"");
    const t = std.testing;
    const m = api.model();
    const pi = api.panelNamed("HP-15C plate").?;
    const gu = layout.gom_units;
    const mmOf = layout.model.measure.mmOf;
    // Typed in inches: held in inches, its unit now.
    try r.field("panel.margins.left", "0.5in");
    try t.expectApproxEqAbs(12.7, mmOf(m.panels.items[pi].content.margins.left), 1e-9);
    try t.expectEqual(gu.inch, m.panels.items[pi].content.margins.left.unit);
    // A bare number is in its unit.
    try r.field("panel.margins.left", "1");
    try t.expectApproxEqAbs(25.4, mmOf(m.panels.items[pi].content.margins.left), 1e-9);
    // Picked from the pop-up: converted to points, the length the same.
    try r.choose("panel.margins.left:unit", "pt");
    try t.expectEqual(gu.pt, m.panels.items[pi].content.margins.left.unit);
    try t.expectApproxEqAbs(25.4, mmOf(m.panels.items[pi].content.margins.left), 1e-9);
    try r.field("panel.margins.left", "+36");
    try t.expectApproxEqAbs(25.4 + 12.7, mmOf(m.panels.items[pi].content.margins.left), 1e-9);
    try r.field("panel.margins.left", "50%");
    try t.expectApproxEqAbs((25.4 + 12.7) / 2.0, mmOf(m.panels.items[pi].content.margins.left), 1e-9);
    // The right margin keeps its own unit.
    try t.expectEqual(gu.mm, m.panels.items[pi].content.margins.right.unit);
    {
        // Its thickness: read in mm by geometry, and another kind refused.
        // Typed in inches: kept in inches, read in mm by geometry.
        try r.field("panel.fab.thickness", "0.1in");
        var fab = api.model().panels.items[pi].part.fab;
        try std.testing.expectEqual(gu.inch, fab.thickness.unit);
        try std.testing.expectEqual(@as(f64, 0.1), fab.thickness.v);
        try std.testing.expectApproxEqAbs(@as(f64, 2.54), fab.thicknessMm(), 1e-12);
        // A bare number is in its unit now.
        try r.field("panel.fab.thickness", "0.125");
        fab = api.model().panels.items[pi].part.fab;
        try std.testing.expectEqual(gu.inch, fab.thickness.unit);
        try std.testing.expectApproxEqAbs(@as(f64, 3.175), fab.thicknessMm(), 1e-12);
        // The pop-up converts: the same thickness, in mm.
        try r.choose("panel.fab.thickness:unit", "mm");
        fab = api.model().panels.items[pi].part.fab;
        try std.testing.expectEqual(gu.mm, fab.thickness.unit);
        try std.testing.expectEqual(@as(f64, 3.175), fab.thickness.v);
        // Another kind is refused.
        try std.testing.expect(try r.refuses("panel.fab.thickness", "30deg"));
        try std.testing.expectEqual(gu.mm, api.model().panels.items[pi].part.fab.thickness.unit);
    }
    {
        // An angle, held in π radians.
        try r.select("\"HP-15C plate\"");
        try r.press("tool.add-array");
        try r.press("ribbon.array.polar-array");
        try r.field("array.around", "8");
        try r.field("array.rings", "1");
        try r.press("array.apply");
        try r.drag(try screen(.{ 40, 40 }), try screen(.{ 60, 40 }));
        try r.field("grid.start-angle", "π/2");
        const polarStart = struct {
            fn f() ?layout.gom_units.Angle {
                const model = api.model();
                for (0..model.parentCount()) |k| {
                    const pa = model.parentAt(k);
                    for (0..model.gridsIn(pa).len) |gi| if (model.gridShape(pa, gi).polar) |p| return p.start;
                }
                return null;
            }
        }.f;
        try std.testing.expectEqual(gu.pirad, polarStart().?.unit);
        try std.testing.expectApproxEqAbs(@as(f64, 0.5), polarStart().?.v, 1e-12);
        // The pop-up converts: π/2 is 90°.
        try r.choose("grid.start-angle:unit", "°");
        try std.testing.expectEqual(gu.deg, polarStart().?.unit);
        try std.testing.expectApproxEqAbs(@as(f64, 90), polarStart().?.v, 1e-12);
    }
}

test "a button is a virtual key: its action runs from a press, and only a shown button can be pressed" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "PC keyboard");
    const kb = "\"PC keyboard (ANSI 104)\"";
    // Not shown with the panel as the context: a script cannot press it.
    try r.select(kb);
    try std.testing.expectError(error.NoSuchElement, r.press("track.remove"));
    try std.testing.expect(api.model().resolve(kb ++ ".Row6") != null);
    // Shown with the track: its press runs region.remove on that track.
    try r.select(kb ++ ".Row6");
    try r.press("track.remove");
    try std.testing.expect(api.model().resolve(kb ++ ".Row6") == null);
    try std.testing.expect(api.model().resolve(kb ++ ".Row5") != null);
    try std.testing.expectEqualStrings("panel", api.contextName());
}

test "what can be done with a thing: its Actions, none of it in Properties; Name tiles asks for its prefix" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "PC keyboard");
    try r.select("\"PC keyboard (ANSI 104)\".Row1");
    try r.frames(2);
    // The keyboard opens the list, for the track.
    try std.testing.expectEqualStrings("", api.dropOpen());
    try r.key(.f10, .lshift);
    try r.frames(2);
    try std.testing.expectEqualStrings("actions", api.dropOpen());
    try std.testing.expect(dvui.tagGet("track.name-tiles") != null);
    try std.testing.expect(dvui.tagGet("panel.release") == null);
    try r.press("track.name-tiles");
    try r.frames(3);
    try dvui.testing.writeText("Q");
    try r.frames(2);
    try r.key(.enter, .none);
    try r.frames(3);
    try std.testing.expect(api.model().resolve("\"PC keyboard (ANSI 104)\".Row1.Q1") != null);
}

test "the discovery path: a track's groups and elements, and which are shown now" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "PC keyboard");
    try r.select("\"PC keyboard (ANSI 104)\".Row1");
    // Its actions are the ribbon's Actions key's.
    try r.press("ribbon.actions");
    try r.frames(2);
    var buf: [64]api.Discovered = undefined;
    // The track's group holds its origin's group and its fields, buttons
    // and values, by logical name.
    const track = api.discover("track", &buf);
    var origin_shown = false;
    var make_tracks: ?api.Discovered = null;
    for (track) |d| {
        if (d.child.group and std.mem.eql(u8, d.child.name, "origin")) origin_shown = d.shown;
        if (std.mem.eql(u8, d.child.name, "make-tracks")) make_tracks = d;
    }
    try std.testing.expect(origin_shown);
    // A track has no rows to make tracks of: listed, not shown.
    try std.testing.expect(make_tracks != null and !make_tracks.?.shown);
    const origin = api.discover("track.origin", &buf);
    try std.testing.expectEqual(2, origin.len);
    for (origin) |d| {
        try std.testing.expect(d.shown);
        try std.testing.expect(d.rect.w > 0);
    }
    // Shown where it is shown, named where it belongs: the flow's
    // buttons are the track's, whatever section they are drawn in.
    for (api.discover("track.flow", &buf)) |d| if (std.mem.eql(u8, d.child.name, "show")) try std.testing.expect(d.shown);
    // And acted on by its name.
    try r.field("track.origin.up", "134");
    const row1 = api.model().resolve("\"PC keyboard (ANSI 104)\".Row1").?.region;
    try std.testing.expectEqual(134, api.model().posOf(api.model().regionsIn(row1.parent)[row1.region]).y);
}

test {
    // The element registry's own tests (ids, the discovery walk).
    _ = @import("elements.zig");
    // The glyph atlas's own tests (eviction).
    _ = @import("glyphs.zig");
}

test "every button in the registry is an action with a handler" {
    if (!chosen(@src().fn_name)) return error.SkipZigTest;
    var buf: [256][]const u8 = undefined;
    const missing = api.unhandledButtons(&buf);
    for (missing) |m| std.debug.print("no handler: {s}\n", .{m});
    try std.testing.expectEqual(0, missing.len);
}

test "a slot edited on the canvas outlines its objects; a click chooses one, measured; the expression's section comes first, on a tile as in a run" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "HP-15C keypad");
    // Close in on the √x key, mid-canvas.
    api.centreOnTile("K1", 30);
    try r.frames(2);
    // The √x key's top slot, edited on the canvas (the key selected by
    // its outline first).
    try r.clickAt(api.tileEdge("K1").?);
    try std.testing.expectEqualStrings("tile", api.contextName());
    try std.testing.expect(!api.eqEditing());
    try r.key(.backslash, .lcontrol);
    try r.frames(2);
    var buf: [16]dvui.Rect.Physical = undefined;
    // Its objects: x, and the radical round it (its field left out).
    const boxes = api.eqBoxes(&buf);
    try std.testing.expectEqual(2, boxes.len);
    const x = boxes[0];
    const radical = boxes[1];
    try std.testing.expect(radical.w > x.w and radical.x < x.x);
    // The expression's section first, naming what is edited.
    _ = try r.rectOf("expression.editing");
    try std.testing.expect((try r.rectOf("expression.editing")).y < (try r.rectOf("tile.designator")).y);
    // A click by an object's outline chooses it: the radical's left edge
    // the radical; x's, x.
    try r.clickAt(.{ .x = radical.x + 1, .y = radical.y + radical.h * 0.6 });
    try r.frames(2);
    try std.testing.expectEqual(glyphic.Kind.radical, api.eqChosenKind().?);
    try std.testing.expect(api.eqMeasured());
    _ = try r.rectOf("expression.gap-before");
    _ = try r.rectOf("expression.baseline");
    try r.clickAt(.{ .x = x.x + x.w - 1, .y = x.y + x.h / 2 });
    try r.frames(2);
    try std.testing.expectEqual(glyphic.Kind.variable, api.eqChosenKind().?);
    try std.testing.expect(api.eqMeasured());
}

test "objects chosen and nudged on the canvas: Ctrl+> chooses, Tab steps, arrows nudge from the neighbour and the baseline, o steps out, 0 clears, Esc types again" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "HP-15C keypad");
    api.centreOnTile("K1", 30);
    try r.frames(2);
    // The √x key's top slot: "$\sqrt{x}$" (the key selected by its outline).
    try r.clickAt(api.tileEdge("K1").?);
    try std.testing.expectEqualStrings("tile", api.contextName());
    try r.key(.backslash, .lcontrol);
    try r.frames(2);
    // Tab among objects from a click by x's outline: x chosen; o: out to
    // the radical.
    var buf: [16]dvui.Rect.Physical = undefined;
    const x = api.eqBoxes(&buf)[0];
    try r.clickAt(.{ .x = x.x + x.w - 1, .y = x.y + x.h / 2 });
    try r.frames(2);
    try std.testing.expectEqual(glyphic.Kind.variable, api.eqChosenKind().?);
    try dvui.testing.writeText("o");
    try r.frames(2);
    try r.frames(2);
    try std.testing.expectEqual(glyphic.Kind.radical, api.eqChosenKind().?);
    // Three nudges right and two up: written into the source in the call
    // form, the object still chosen; the measure follows.
    for (0..3) |_| try r.key(.right, .none);
    for (0..2) |_| try r.key(.up, .none);
    try r.frames(2);
    const tile = api.model().findTile("K1").?;
    const track = api.model().prototypeOf(tile).tracks.items[0].id;
    const text = try api.model().tileTrackText(std.testing.allocator, tile, track);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("$\\set(space_before: 0.06, shift_y: 0.04){\\sqrt{x}}$", text);
    try std.testing.expectEqual(glyphic.Kind.radical, api.eqChosenKind().?);
    try std.testing.expect(api.eqMeasured());
    // Tab: the next object, x inside it.
    try r.key(.tab, .none);
    try r.frames(2);
    try std.testing.expectEqual(glyphic.Kind.variable, api.eqChosenKind().?);
    // Back on the radical, 0 clears it; the source as it was.
    try dvui.testing.writeText("o");
    try r.frames(2);
    try dvui.testing.writeText("0");
    try r.frames(2);
    try r.frames(2);
    const back = try api.model().tileTrackText(std.testing.allocator, tile, track);
    defer std.testing.allocator.free(back);
    try std.testing.expectEqualStrings("$\\sqrt{x}$", back);
    // Esc: typing again, the caret after it; Ctrl+> chooses what is there.
    try r.key(.escape, .none);
    try r.frames(2);
    try std.testing.expect(!api.eqPicking());
    try r.key(.left, .none);
    try r.key(.period, .lcontrol);
    try r.frames(2);
    try std.testing.expect(api.eqPicking());
}

test "Ctrl+< and Ctrl+> go a level out and in: a key's text, the key, its track, its panel, the canvas, and back the same way" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "PC keyboard");
    api.centreOnTile("K30", 10);
    try r.frames(2);
    try r.clickAt(api.tileEdge("K30").?);
    try std.testing.expectEqualStrings("tile", api.contextName());
    // In: its text, then the word in it chosen.
    try r.key(.period, .lcontrol);
    try std.testing.expect(api.eqEditing());
    try std.testing.expect(!api.eqPicking());
    try r.key(.period, .lcontrol);
    try std.testing.expect(api.eqPicking());
    // Out, Shift or not: typing, the key, its track, its panel, the canvas.
    try r.key(.comma, .lcontrol);
    try std.testing.expect(api.eqEditing() and !api.eqPicking());
    try r.key(.comma, .lcontrol);
    try std.testing.expect(!api.eqEditing());
    try std.testing.expectEqualStrings("tile", api.contextName());
    try r.key(.comma, @fromBackingInt(@intCast(@backingInt(dvui.enums.Mod.lcontrol) | @backingInt(dvui.enums.Mod.lshift))));
    try std.testing.expectEqualStrings("region", api.contextName());
    // The track it lies in (the keyboard's second row), not its flow's first.
    try std.testing.expectEqualStrings("Row2", api.contextRegionName().?);
    try r.key(.comma, .lcontrol);
    try std.testing.expectEqualStrings("panel", api.contextName());
    try r.key(.comma, .lcontrol);
    try std.testing.expectEqualStrings("space", api.contextName());
    try std.testing.expect(api.contextIsCanvas());
    // Back in the way it came: the panel, the track, the key, its text.
    try r.key(.period, .lcontrol);
    try std.testing.expect(!api.contextIsCanvas());
    try r.key(.period, .lcontrol);
    try std.testing.expectEqualStrings("region", api.contextName());
    try r.key(.period, .lcontrol);
    try std.testing.expectEqualStrings("tile", api.contextName());
    try std.testing.expectEqualStrings("K30", api.contextTile().?);
    try r.key(.period, .lcontrol);
    try std.testing.expect(api.eqEditing());
    // A track chosen afresh: in goes to its content, the flow cursor.
    try r.key(.escape, .none);
    try r.select("\"PC keyboard (ANSI 104)\".Row1");
    try r.key(.period, .lcontrol);
    try std.testing.expect(api.flowCursor());
    // In again: the item after the cursor, the first key.
    try r.key(.period, .lcontrol);
    try std.testing.expectEqualStrings("K1", api.contextTile().?);
}

test "pointing: by a key's outline the key, inside it a slot's text, the caret where pressed" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "HP-15C keypad");
    const cw = dvui.currentWindow();
    api.centreOnTile("K3", 30);
    try r.frames(2);
    // Near the outline: the key is highlighted, and a press selects it.
    const edge = api.tileEdge("K3").?;
    _ = try cw.addEventMouseMotion(.{ .pt = edge });
    try r.frames(2);
    try std.testing.expectEqualStrings("tile", api.hoverKind().?);
    try r.clickAt(edge);
    try std.testing.expectEqualStrings("tile", api.contextName());
    try std.testing.expect(!api.eqEditing());
    // Inside, on the g slot's text (LOG) at its end: that slot edited,
    // the caret after the last letter.
    const g = api.slotRect("K3", "g").?;
    const end: dvui.Point.Physical = .{ .x = g.x + g.w - 1, .y = g.y + g.h / 2 };
    _ = try cw.addEventMouseMotion(.{ .pt = end });
    try r.frames(2);
    try std.testing.expectEqualStrings("slot", api.hoverKind().?);
    try r.clickAt(end);
    try std.testing.expect(api.eqEditing());
    try dvui.testing.writeText("Z");
    try r.frames(2);
    try std.testing.expectEqualStrings("LOGZ", api.eqText().?);
    // Out of it (Esc), then at its start: the caret before the first
    // letter. (Pressed while editing, the very edge of a word is the
    // word's outline: it would choose the word.)
    try r.key(.escape, .none);
    // (Centred, the text grew both ways: its box found again.)
    const g2 = api.slotRect("K3", "g").?;
    try r.clickAt(.{ .x = g2.x + 1, .y = g2.y + g2.h / 2 });
    try dvui.testing.writeText("A");
    try r.frames(2);
    try std.testing.expectEqualStrings("ALOGZ", api.eqText().?);
    // The key's other slot, pressed while this one is edited: that one.
    const top = api.slotRect("K3", "top").?;
    try r.clickAt(.{ .x = top.x + top.w / 2, .y = top.y + top.h / 2 });
    try std.testing.expect(api.eqEditing());
    try std.testing.expect(std.mem.indexOf(u8, api.eqText().?, "10") != null);
}

test "Select boundaries: a mode toggled by its button or B, kept through Esc; the nearest boundary; a click selects its container, its drag points shown; empty canvas or frame chosen, the mode on or off" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "HP-15C keypad");
    defer api.setBoundaryMode(false);
    api.centreOnTile("K3", 20);
    try r.frames(2);
    try r.press("tool.select-boundaries");
    try std.testing.expect(api.boundaryMode());
    try std.testing.expectEqualStrings("select", api.toolName());
    // On the key's text: text is text in this mode too (as in a text
    // track), so a click there edits it.
    const g = api.slotRect("K3", "g").?;
    const on_text: dvui.Point.Physical = .{ .x = g.x + g.w / 2, .y = g.y + g.h / 2 };
    const cw = dvui.currentWindow();
    _ = try cw.addEventMouseMotion(.{ .pt = on_text });
    try r.frames(2);
    try std.testing.expectEqualStrings("slot", api.hoverKind().?);
    try r.clickAt(on_text);
    try std.testing.expect(api.eqEditing());
    try r.key(.escape, .none);
    try r.key(.escape, .none);
    // Inside the key off its text: the key's boundary (the nearest); a
    // click selects the key.
    const c = api.tileEdge("K3").?;
    _ = try cw.addEventMouseMotion(.{ .pt = c });
    try r.frames(2);
    try std.testing.expectEqualStrings("tile", api.hoverKind().?);
    try r.clickAt(c);
    try std.testing.expectEqualStrings("tile", api.contextName());
    try std.testing.expect(!api.eqEditing());
    // Esc leaves the mode on.
    try r.key(.escape, .none);
    try std.testing.expect(api.boundaryMode());
    // Near the keys panel's edge: the panel, made the selection with its
    // drag points.
    api.setView(0, 0, 4);
    try r.frames(2);
    const pe = api.panelEdge("HP-15C keys").?;
    try r.clickAt(pe);
    try std.testing.expectEqualStrings("panel", api.contextName());
    try std.testing.expectEqual(1, api.selectionCount());
    try std.testing.expect(api.handleCount() > 0);
    // B turns it off, and on again.
    try r.key(.b, .none);
    try std.testing.expect(!api.boundaryMode());
    try r.key(.b, .none);
    try std.testing.expect(api.boundaryMode());
    {
        for ([_]bool{ false, true }) |boundaries| {
            api.setBoundaryMode(boundaries);
            // A key chosen, then a click well away from every boundary.
            api.centreOnTile("K3", 20);
            try r.frames(2);
            try r.clickAt(api.tileCenter("K3").?);
            try std.testing.expectEqualStrings("tile", api.contextName());
            api.setView(0, 0, 4);
            try r.frames(2);
            try r.clickAt(api.screenOf(-60, -60).?);
            try r.frames(2);
            try std.testing.expect(api.contextIsCanvas());
            try std.testing.expectEqual(0, api.selectionCount());
            // The canvas's tools: a sketch, tracks, a shape (a container,
            // promoted to make a panel), an area.
            _ = try r.rectOf("tool.new-sketch");
            _ = try r.rectOf("tool.layout-column-of-rows");
            _ = try r.rectOf("tool.add-shape");
            _ = try r.rectOf("tool.select-area");
        }
        // The same in a frame: what Select area takes moved into a new one.
        api.setBoundaryMode(false);
        try r.press("tool.select-area");
        try r.drag(api.screenOf(-5, -5).?, api.screenOf(200, 140).?);
        try r.frames(2);
        try r.press("selection.move-to-a-new-frame");
        try r.frames(4);
        try std.testing.expectEqual(1, api.shownSpace());
        // What was moved stays chosen; a click on the frame's empty part
        // chooses the frame.
        try std.testing.expect(!api.contextIsCanvas());
        api.setBoundaryMode(true);
        api.setView(0, 0, 2);
        try r.frames(2);
        try r.clickAt(api.screenOf(-60, -60).?);
        try r.frames(2);
        try std.testing.expect(api.contextIsCanvas());
        try std.testing.expectEqual(1, api.shownSpace());
        try std.testing.expectEqual(0, api.selectionCount());
        _ = try r.rectOf("tool.new-sketch");
        _ = try r.rectOf("tool.add-shape");
    }
}

test "construction lines: made by a drag and by two clicks, chosen by a click near one, held vertical, removed by Delete" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try wideView(&r);
    try r.press("tool.construction-line");
    try std.testing.expectEqualStrings("construction", api.toolName());
    // A drag from (80, 50) to (110, 80) mm, mid-canvas: a 45° line.
    try r.drag(api.screenOf(80, 50).?, api.screenOf(110, 80).?);
    try std.testing.expectEqual(1, api.guides().len);
    try std.testing.expectApproxEqAbs(45, layout.model.measure.degOf(api.guides()[0].angle), 1);
    // A click at (70, 20), released where pressed, then a click at
    // (130, 20): a horizontal line.
    try r.clickAt(api.screenOf(70, 20).?);
    try std.testing.expectEqual(1, api.guides().len);
    try r.clickAt(api.screenOf(130, 20).?);
    try std.testing.expectEqual(2, api.guides().len);
    try std.testing.expectApproxEqAbs(0, layout.model.measure.degOf(api.guides()[1].angle), 1);
    try std.testing.expectEqualStrings("guide", api.contextName());
    // Esc ends the tool; a click near the first line, far off where it was
    // drawn (it runs on), chooses it.
    try r.key(.escape, .none);
    try std.testing.expectEqualStrings("select", api.toolName());
    try r.clickAt(api.screenOf(125, 95).?);
    try std.testing.expectEqualStrings("guide", api.contextName());
    // Held vertical: its angle 90.
    try r.choose("guide.held", "vertical");
    try std.testing.expectEqual(90, layout.model.measure.degOf(api.guides()[0].angle));
    // Delete removes it.
    try r.key(.delete, .none);
    try std.testing.expectEqual(1, api.guides().len);
}

test "a click puts the caret anywhere inside an expression's braces: between a word's letters, after a script's last character" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "HP-15C keypad");
    api.centreOnTile("K13", 30);
    try r.frames(2);
    // SIN's g legend: $\mathrm{SIN}^{-1}$.
    const g = api.slotRect("K13", "g").?;
    // Its right end, high (the superscript): in the script, after its 1.
    try r.clickAt(.{ .x = g.x + g.w - 1, .y = g.y + g.h * 0.2 });
    try std.testing.expect(api.eqEditing());
    try dvui.testing.writeText("2");
    try r.frames(2);
    try std.testing.expectEqualStrings("$\\mathrm{SIN}^{-12}$", api.eqText().?);
    try r.key(.escape, .none);
    // Between S and I of SIN (low, in the base): inside \mathrm{…}.
    const g2 = api.slotRect("K13", "g").?;
    const sin = api.slotGlyphs("K13", "g", 0, 3).?;
    try r.clickAt(.{ .x = (sin[0] + sin[1]) / 2, .y = g2.y + g2.h * 0.75 });
    try dvui.testing.writeText("x");
    try r.frames(2);
    try std.testing.expectEqualStrings("$\\mathrm{SxIN}^{-12}$", api.eqText().?);
    // Up into the script, by where it shows; Down out of it.
    try r.key(.up, .none);
    try dvui.testing.writeText("3");
    try r.frames(2);
    try std.testing.expectEqualStrings("$\\mathrm{SxIN}^{3-12}$", api.eqText().?);
    try r.key(.home, .none);
    try r.key(.down, .none);
    try dvui.testing.writeText("y");
    try r.frames(2);
    try std.testing.expectEqualStrings("$\\mathrm{SxINy}^{3-12}$", api.eqText().?);
}

test "a window's tabs: + adds a context from its pop-up (by a click, or by typing and Enter), × takes a tab off, the split button splits; a split's grip swaps sides, stacks, evens it out" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try openExample(&r, "PC keyboard");
    api.closeOtherTabs();
    try r.frames(2);
    try std.testing.expectEqual(1, api.windowCount());
    try std.testing.expectEqual(1, api.activeTabs());
    // +: the pop-up; the legend sheet chosen in it, a tab in this window.
    try r.press("views.add");
    try r.frames(2);
    try std.testing.expect(api.addingView());
    const name = api.model().sheets.items[0].name;
    var kb: [96]u8 = undefined;
    var n: usize = 0;
    var dash = false;
    for (name) |c| {
        if (std.ascii.isAlphanumeric(c)) {
            if (dash and n > 0) {
                kb[n] = '-';
                n += 1;
            }
            dash = false;
            kb[n] = std.ascii.toLower(c);
            n += 1;
        } else dash = true;
    }
    var ib: [128]u8 = undefined;
    try r.press(try std.fmt.bufPrint(&ib, "views.contexts.{s}", .{kb[0..n]}));
    try r.frames(2);
    try std.testing.expect(!api.addingView());
    try std.testing.expectEqual(.sheet, api.activeView().kind);
    try std.testing.expectEqual(1, api.windowCount());
    try std.testing.expectEqual(2, api.activeTabs());
    // ×: off the tabs, the canvas shown again.
    try r.run("views.close");
    try std.testing.expectEqual(.canvas, api.activeView().kind);
    try std.testing.expectEqual(1, api.activeTabs());
    // By its key, then typing part of the sheet's name and Enter.
    try r.key(.t, .lcontrol);
    try r.frames(2);
    try std.testing.expect(api.addingView());
    try dvui.testing.writeText(name[0..@min(name.len, 4)]);
    try r.frames(1);
    try r.key(.enter, .none);
    try r.frames(2);
    try std.testing.expect(!api.addingView());
    try std.testing.expectEqual(.sheet, api.activeView().kind);
    try std.testing.expectEqual(2, api.activeTabs());
    // Choosing a context already in the window selects its tab.
    try r.run("views.add");
    try r.frames(2);
    try r.press("views.contexts.canvas");
    try r.frames(2);
    try std.testing.expectEqual(.canvas, api.activeView().kind);
    try std.testing.expectEqual(2, api.activeTabs());
    // The split button: two windows; the last tab of one off, one again.
    try r.press("views.split-across");
    try r.frames(2);
    try std.testing.expectEqual(2, api.windowCount());
    try std.testing.expectEqual(1, api.activeTabs());
    {
        var sp = api.activeSplit().?;
        try std.testing.expect(!sp.first);
        try std.testing.expectEqual(0, sp.dir);
        // The grip: its options; Swap sides puts the active view first.
        try r.press("views.divider");
        try r.frames(2);
        try std.testing.expect(api.dividerMenuOpen());
        try r.press("views.swap");
        try r.frames(2);
        try std.testing.expect(!api.dividerMenuOpen());
        try std.testing.expect(api.activeSplit().?.first);
        // Stacked.
        try r.press("views.divider");
        try r.frames(2);
        try r.press("views.turn");
        try r.frames(2);
        sp = api.activeSplit().?;
        try std.testing.expectEqual(1, sp.dir);
        // Dragged off the middle, then the divider double-clicked: even again.
        const g = try r.rectOf("views.divider");
        const mid: dvui.Point.Physical = .{ .x = g.x - 40, .y = g.y + g.h / 2 };
        try r.drag(mid, .{ .x = mid.x, .y = mid.y + 200 });
        try std.testing.expect(api.activeSplit().?.ratio > 0.51);
        const g2 = try r.rectOf("views.divider");
        const at: dvui.Point.Physical = .{ .x = g2.x - 40, .y = g2.y + g2.h / 2 };
        try r.doubleClickAt(at);
        try std.testing.expectApproxEqAbs(0.5, api.activeSplit().?.ratio, 1e-6);
    }
    try r.key(.w, .lcontrol);
    try r.frames(2);
    try std.testing.expectEqual(1, api.windowCount());
}

test "preview tabs: a context opened from the Browser takes the window's preview tab; work in it or a double-click keeps it" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // The new project's empty part's tab closed: the example's canvas the
    // window's one tab.
    try openExample(&r, "PC keyboard");
    api.closeOtherTabs();
    try r.frames(2);
    try std.testing.expect(api.makeSheetLikeFirst("Second legends"));
    try r.frames(2);
    // The first sheet, opened: a preview tab beside the canvas.
    api.openSheetFromBrowser(0);
    try r.frames(2);
    try std.testing.expectEqual(.sheet, api.activeView().kind);
    try std.testing.expect(api.isPreview(api.activeIndex()));
    try std.testing.expectEqual(2, api.activeTabs());
    // The second, opened: in the preview's place, the first gone.
    api.openSheetFromBrowser(1);
    try r.frames(2);
    try std.testing.expectEqual(2, api.activeTabs());
    try std.testing.expectEqual(0, api.sheetViews(0));
    try std.testing.expectEqual(1, api.sheetViews(1));
    try std.testing.expect(api.isPreview(api.activeIndex()));
    // Work in it: kept. The first opened again is a new preview beside it.
    // (Nothing goes in above row 1, the titles.)
    const second = api.activeIndex();
    api.chooseSheetCell(1, 0);
    try r.press("sheet.cell.insert-rows");
    try r.frames(2);
    try std.testing.expect(!api.isPreview(second));
    api.openSheetFromBrowser(0);
    try r.frames(2);
    try std.testing.expectEqual(3, api.activeTabs());
    try std.testing.expect(api.isPreview(api.activeIndex()));
    try std.testing.expectEqual(1, api.sheetViews(1));
    // From the + pop-up: chosen, so kept, not a preview.
    try r.run("views.close");
    try r.run("views.add");
    try r.frames(2);
    try r.press("views.contexts.keyboardlegends");
    try r.frames(2);
    try std.testing.expect(!api.isPreview(api.activeIndex()));
}

test "a sheet's formulas run as Wasm" {
    var r = try Run.start(@src());
    defer r.stop();
    // The new project's empty part, started with a worksheet.
    try r.key(.m, .none);
    try r.key(.w, .none);
    try r.frames(2);
    const cells = [_][]const u8{ "12", "=2in", "=B2*B3 + 5 mm", "=IF(B2 > 10, B4/2, 0)", "=B2/0", "=B6 + 1", "=SUM(B2:B2)*2", "=IF(B2 = \"HELLO\", \"yes\", \"no\")", "=INDEX(B2:B4, 1)" };
    for (cells, 1..) |t, i| try api.setSheetCell(0, i, 1, t);
    try r.frames(2);
    var buf: [64]u8 = undefined;
    // The error passed from cell to cell.
    try std.testing.expectEqualStrings("#DIV/0!", api.formulaShown(0, 6, 1, &buf).?);
    try std.testing.expectEqualStrings("24", api.formulaShown(0, 7, 1, &buf).?);
    try std.testing.expectEqualStrings("no", api.formulaShown(0, 8, 1, &buf).?);
    const before = api.formulasCompiled();
    try std.testing.expectEqual(8, before.compiled);
    // The number changed: what reads it follows.
    try api.setSheetCell(0, 1, 1, "8");
    try r.frames(2);
    try std.testing.expectEqualStrings("0", api.formulaShown(0, 4, 1, &buf).?);
    try std.testing.expectEqualStrings("16", api.formulaShown(0, 7, 1, &buf).?);
    const after = api.formulasCompiled();
    try std.testing.expect(after.ran > before.ran);
    // A cell of text.
    try api.setSheetCell(0, 1, 1, "hello");
    try r.frames(2);
    try std.testing.expectEqualStrings("#VALUE!", api.formulaShown(0, 3, 1, &buf).?);
    try std.testing.expectEqualStrings("yes", api.formulaShown(0, 8, 1, &buf).?);
    try std.testing.expectEqualStrings("hello", api.formulaShown(0, 9, 1, &buf).?);
}

test "the ribbon's Layers panel: the view's own layers (the grid, flow marks) and the document's, top first, each hidden by its eye and moved by its grip; the grid's settings document steps" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try r.press("ribbon.layers");
    try r.frames(3);
    {
        // The grid is the canvas's: shown and its spacing are document steps,
        // undone like any; its look is a preference.
        try r.press("layers-palette.grid.choose");
        try r.frames(2);
        try r.field("view-layer.spacing", "5");
        try r.frames(2);
        try std.testing.expectEqual(5, api.model().spaces.items[0].grid_spacing);
        try r.press("layers-palette.grid.shown");
        try r.frames(2);
        try std.testing.expect(!api.model().spaces.items[0].overlays.grid.shown);
        try r.run("edit.undo");
        try r.frames(2);
        try std.testing.expect(api.model().spaces.items[0].overlays.grid.shown);
        try r.run("edit.undo");
        try r.frames(2);
        try std.testing.expectEqual(0, api.model().spaces.items[0].grid_spacing);
        try r.choose("view-layer.look", "Pluses");
        try r.frames(2);
        try std.testing.expectEqual(0, api.model().spaces.items[0].grid_spacing);
    }
    {
        // One of the view's own layers, at the back: dragged over the
        // document's.
        try std.testing.expectEqual(0, api.viewLayer("grid").?.below);
        try std.testing.expect(api.viewLayer("grid").?.shown);
        // The grid, last in the list, dragged by its grip above Layer1.
        const doc = try r.rectOf("layers-palette.layer1.choose");
        const eye = try r.rectOf("layers-palette.grid.shown");
        const grip_x = doc.x + doc.w + 8;
        try r.drag(.{ .x = grip_x, .y = eye.y + eye.h / 2 }, .{ .x = grip_x, .y = doc.y + doc.h * 0.2 });
        try r.frames(3);
        try std.testing.expectEqual(std.math.maxInt(u16), api.viewLayer("grid").?.below);
        // The document's layer is where it was.
        try std.testing.expectEqualStrings("Layer1", api.model().nameOf(api.shownLayers()[0]));
    }
    {
        // Flow marks, in front: hidden by the eye, shown again, and moved
        // behind the document's layer.
        try std.testing.expect(api.viewLayer("flow_marks").?.shown);
        try std.testing.expectEqual(std.math.maxInt(u16), api.viewLayer("flow_marks").?.below);
        try r.press("layers-palette.flow-marks.shown");
        try r.frames(2);
        try std.testing.expect(!api.viewLayer("flow_marks").?.shown);
        try r.press("layers-palette.flow-marks.shown");
        try r.frames(2);
        try std.testing.expect(api.viewLayer("flow_marks").?.shown);
        // Dragged by its grip below the document's layer.
        const doc = try r.rectOf("layers-palette.layer1.choose");
        const eye = try r.rectOf("layers-palette.flow-marks.shown");
        const grip_x = doc.x + doc.w + 8;
        try r.drag(.{ .x = grip_x, .y = eye.y + eye.h / 2 }, .{ .x = grip_x, .y = doc.y + doc.h * 0.9 });
        try r.frames(3);
        try std.testing.expect(api.viewLayer("flow_marks").?.below < std.math.maxInt(u16));
    }
    {
        // The document's layers.
        try std.testing.expectEqualStrings("layers", api.dropOpen());
        // Two more layers: Layer1 at the bottom, Layer3 on top.
        try r.press("layers-palette.add-layer");
        try r.frames(2);
        try r.press("layers-palette.add-layer");
        try r.frames(2);
        var ls = api.shownLayers();
        try std.testing.expectEqual(3, ls.len);
        try std.testing.expectEqualStrings("Layer3", api.model().nameOf(ls[2]));
        // Its eye hides Layer2.
        try r.press("layers-palette.layer2.shown");
        try r.frames(2);
        ls = api.shownLayers();
        try std.testing.expect(!api.shownLayerLook(1).visible);
        try std.testing.expect(api.shownLayerLook(2).visible);
        // Layer3, shown first, dragged by its grip (at its row's right end)
        // below Layer1: to the bottom of the stack.
        const top = try r.rectOf("layers-palette.layer3.choose");
        const bottom = try r.rectOf("layers-palette.layer1.choose");
        const grip = try r.rectOf("layers-palette.layer3.grip");
        const grip_x = grip.x + grip.w / 2;
        try r.drag(.{ .x = grip_x, .y = top.y + top.h / 2 }, .{ .x = grip_x, .y = bottom.y + bottom.h * 1.2 });
        try r.frames(3);
        ls = api.shownLayers();
        try std.testing.expectEqualStrings("Layer3", api.model().nameOf(ls[0]));
        try std.testing.expectEqualStrings("Layer1", api.model().nameOf(ls[1]));
        try std.testing.expectEqualStrings("Layer2", api.model().nameOf(ls[2]));
        // One undo step: undone at once.
        try r.run("edit.undo");
        try r.frames(2);
        ls = api.shownLayers();
        try std.testing.expectEqualStrings("Layer3", api.model().nameOf(ls[2]));
    }
}

test "the ribbon: the canvas tools there, each with its key; R, then a drag, lays out rows on the canvas; Add shape's ▾ opens its kinds, one chosen picks the tool; R tapped opens no drop; L the Layers panel, Esc closes it" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    // The canvas takes the keys once clicked in.
    try r.clickAt(api.screenOf(150, 100).?);
    // On the canvas, Add shape: a shape is a container.
    _ = try r.rectOf("tool.layout-column-of-rows");
    _ = try r.rectOf("tool.add-shape");
    // (P is Promote to panel since 2 Dec: Add panel is gone; a panel is a
    // shape promoted.)
    try r.key(.a, .none);
    try std.testing.expectEqualStrings("select_area", api.toolName());
    try r.key(.escape, .none);
    try r.press("tool.construction-line");
    try std.testing.expectEqualStrings("construction", api.toolName());
    try r.key(.escape, .none);
    // Inside a panel it is there.
    try openExample(&r, "PC keyboard");
    try r.select("\"PC keyboard (ANSI 104)\"");
    _ = try r.rectOf("tool.add-shape");
    try r.press("ribbon.drop.shape");
    try r.frames(3);
    try std.testing.expectEqualStrings("shape", api.dropOpen());
    try r.press("ribbon.shape.circle");
    try r.frames(2);
    try std.testing.expectEqualStrings("", api.dropOpen());
    try std.testing.expectEqualStrings("add_art", api.toolName());
    try r.key(.escape, .none);
    // R tapped: rows, no drop.
    try r.clickAt(api.screenOf(-20, -20).?);
    try r.key(.r, .none);
    try r.frames(2);
    try std.testing.expectEqualStrings("add_tracks", api.toolName());
    try std.testing.expectEqualStrings("", api.dropOpen());
    try r.key(.escape, .none);
    // L: the Layers panel; Esc closes it.
    try r.clickAt(api.screenOf(-20, -20).?);
    try r.key(.l, .none);
    try r.frames(3);
    try std.testing.expectEqualStrings("layers", api.dropOpen());
    try r.key(.escape, .none);
    try r.frames(2);
    try std.testing.expectEqualStrings("", api.dropOpen());
    {
        // R, then a drag.
        const panels = api.model().panels.items.len;
        api.setView(-100, 30, 3);
        try r.frames(2);
        try r.clickAt(api.screenOf(-100, 80).?);
        try r.key(.r, .none);
        try std.testing.expectEqualStrings("add_tracks", api.toolName());
        try r.drag(api.screenOf(-160, 60).?, api.screenOf(-40, 0).?);
        try r.frames(2);
        // Straight on the canvas: a container of its own there, in no panel.
        try std.testing.expectEqual(panels, api.model().panels.items.len);
        try std.testing.expect(api.model().spaces.items[0].regions.items.len > 0);
    }
}

test "reveal: a choice in the Browser brings it into view, moving only as much as it must, and its view forward; stepping by keys does too; pointing does not move it" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "PC keyboard");
    const kb = "tree/Untitled/Canvas, mm/PC keyboard (ANSI 104)";
    const inside = struct {
        fn f(b: dvui.Rect.Physical) bool {
            const c = api.canvasClear().?;
            return b.x >= c.x and b.y >= c.y and b.x + b.w <= c.x + c.w and b.y + b.h <= c.y + c.h;
        }
    }.f;
    // Already in view: nothing moves.
    try r.click(kb);
    try r.frames(2);
    try std.testing.expect(inside(api.contextOnScreen().?));
    const v0 = api.viewNow();
    try r.click(kb ++ "/Row2");
    try r.frames(2);
    const v1 = api.viewNow();
    try std.testing.expect(v1.cx == v0.cx and v1.cy == v0.cy and v1.ppm == v0.ppm);
    // Out of view: a pan brings it in, the zoom kept.
    api.setView(v0.cx + 2000, v0.cy - 1500, v0.ppm);
    try r.frames(2);
    try r.click(kb ++ "/Row4");
    try r.frames(2);
    const v2 = api.viewNow();
    try std.testing.expect(v2.ppm == v0.ppm);
    try std.testing.expect(inside(api.contextOnScreen().?));
    // Too big at this zoom: out just enough, and inside.
    api.setView(v0.cx + 900, v0.cy, v0.ppm * 12);
    try r.frames(2);
    try r.click(kb ++ "/Row3");
    try r.click(kb);
    try r.frames(2);
    const v3 = api.viewNow();
    try std.testing.expect(v3.ppm < v0.ppm * 12);
    try std.testing.expect(inside(api.contextOnScreen().?));
    // The action from the View menu does the same.
    api.setView(v0.cx - 3000, v0.cy, v0.ppm);
    try r.frames(2);
    try r.run("view.reveal");
    try r.frames(2);
    try std.testing.expect(inside(api.contextOnScreen().?));
    {
        // Close in on a key and click it: pointing moves nothing.
        api.centreOnTile("K30", 40);
        try r.frames(2);
        const w0 = api.viewNow();
        try r.clickAt(api.tileCenter("K30").?);
        try r.frames(2);
        try std.testing.expectEqualStrings("tile", api.contextName());
        const w1 = api.viewNow();
        try std.testing.expect(w1.cx == w0.cx and w1.cy == w0.cy and w1.ppm == w0.ppm);
        // A level out (Ctrl+<): its track, too long to fit at this zoom,
        // revealed: zoomed out just enough, and inside.
        try r.key(.comma, .lcontrol);
        try r.frames(3);
        // (The first leaves the key's text level; the second goes to its track.)
        try r.key(.comma, .lcontrol);
        try r.frames(3);
        try std.testing.expect(!std.mem.eql(u8, api.contextName(), "tile"));
        try std.testing.expect(inside(api.contextOnScreen().?));
        try std.testing.expect(api.viewNow().ppm < w0.ppm);
        // The flow cursor stepped by an arrow while the view is elsewhere: the
        // cursor revealed, the zoom kept.
        try r.cursor("\"PC keyboard (ANSI 104)\".Row1", 0);
        try r.frames(2);
        const w2 = api.viewNow();
        api.setView(w2.cx + 3000, w2.cy, w2.ppm);
        try r.frames(2);
        try r.key(.right, .none);
        try r.frames(3);
        try std.testing.expect(inside(api.cursorOnScreen().?));
        try std.testing.expect(api.viewNow().ppm == w2.ppm);
    }
    {
        api.closeOtherTabs();
        try r.frames(2);
        // A sheet view made current in the canvas's window.
        api.openSheetFromBrowser(0);
        try r.frames(2);
        try std.testing.expectEqual(.sheet, api.activeView().kind);
        try std.testing.expectEqual(2, api.activeTabs());
        // A track chosen: the window's canvas tab comes forward, no new tab,
        // and the track is in view.
        try r.click("tree/Untitled/Canvas, mm/PC keyboard (ANSI 104)/Row5");
        try r.frames(2);
        try std.testing.expectEqual(.canvas, api.activeView().kind);
        try std.testing.expectEqual(2, api.activeTabs());
        try std.testing.expect(inside(api.contextOnScreen().?));
    }
}

test "browser: a choice on the canvas opens nothing; the closed row holding it is marked; Reveal opens down to it; what is open is kept with the file" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "PC keyboard");
    const kb = "tree/Untitled/Canvas, mm/PC keyboard (ANSI 104)";
    // The example opens with its panel closed: no rows, no keys listed.
    try r.frames(2);
    try std.testing.expect(dvui.tagGet(kb) != null);
    try std.testing.expect(dvui.tagGet(kb ++ "/Row2") == null);
    // A key chosen: nothing opens, the panel's row holds it.
    try r.select("\"PC keyboard (ANSI 104)\".Row2.K30");
    try r.frames(2);
    try std.testing.expect(dvui.tagGet(kb ++ "/Row2") == null);
    try std.testing.expectEqual(api.foldKeyOfPanel(0), api.browserMark().?);
    // Reveal in Browser: open down to it, the key's row shown.
    try r.run("browser.reveal");
    try r.frames(3);
    try std.testing.expect(dvui.tagGet(kb ++ "/Row2") != null);
    try std.testing.expect(api.browserMark() == null);
    // Collapse: back to the panel, marked again.
    try r.run("browser.collapse");
    try r.frames(3);
    try std.testing.expect(dvui.tagGet(kb ++ "/Row2") == null);
    try std.testing.expectEqual(api.foldKeyOfPanel(0), api.browserMark().?);
    {
        // Kept with the file.
        try r.openTreeTo(kb ++ "/Row3/K40  W");
        try std.testing.expect(dvui.tagGet(kb ++ "/Row3") != null);
        const path = scratch ++ "/folds.gnf";
        try saveAs(&r, path);
        const opened = "tree/folds.gnf/Canvas, mm/PC keyboard (ANSI 104)";
        // Closed, then opened from the file: as it was left.
        try r.click(opened ++ "#open");
        try r.frames(2);
        try std.testing.expect(dvui.tagGet(opened ++ "/Row3") == null);
        try r.run("file.close-part");
        try r.frames(3);
        try r.click("menu.file");
        try r.click("menu.file.open");
        try dvui.testing.pressKey(.a, .lcontrol);
        try r.frames(1);
        try dvui.testing.writeText(path);
        try r.frames(1);
        try r.key(.enter, .none);
        try r.frames(5);
        try std.testing.expect(dvui.tagGet(opened ++ "/Row3/K40  W") != null);
    }
}

test "reveal: a manufacturing view stays when the Browser chooses what it shows, and reveals it there" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try openExample(&r, "HP-15C keypad");
    try r.select("Plans.Plan1");
    try r.press("plan.open-in-a-manufacturing-view");
    try r.frames(2);
    try std.testing.expectEqual(.manufacture, api.activeView().kind);
    const v0 = api.activeView();
    // Looking far off: the keys' panel, chosen in the Browser, is brought
    // in, the zoom kept, the plan's view still the one shown.
    api.setActiveLook(v0.cx + 3000, v0.cy, v0.ppm);
    try r.frames(2);
    try r.click("tree/Untitled/Canvas, mm/HP-15C keys");
    try r.frames(3);
    const v1 = api.activeView();
    try std.testing.expectEqual(.manufacture, v1.kind);
    try std.testing.expect(v1.ppm == v0.ppm);
    try std.testing.expect(@abs(v1.cx - v0.cx) < 1000);
    // Chosen again, already in view: nothing moves.
    try r.click("tree/Untitled/Canvas, mm/HP-15C keys");
    try r.frames(3);
    const v2 = api.activeView();
    try std.testing.expect(v2.cx == v1.cx and v2.cy == v1.cy and v2.ppm == v1.ppm);
}

test "the Text style panel: a style added there; new rows still take their flow's template's style" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try wideView(&r);
    try r.clickAt(api.screenOf(150, 100).?);
    try r.press("ribbon.styles");
    try r.frames(3);
    try std.testing.expectEqualStrings("styles", api.dropOpen());
    try r.press("styles-palette.add-style");
    try r.frames(2);
    const m = api.model();
    try std.testing.expectEqual(1, m.styles.items.len);
    try r.key(.escape, .none);
    try r.frames(2);
    try r.clickAt(api.screenOf(150, 100).?);
    try r.key(.r, .none);
    try r.drag(api.screenOf(40, 120).?, api.screenOf(160, 60).?);
    try r.frames(2);
    // Rows drawn straight on the canvas are its own, in no panel. A new
    // text layout's flow takes the styles of the template chosen in the
    // tool's options (the Default: Label), not the panel's style.
    const regs = m.spaces.items[0].regions.items;
    try std.testing.expectEqual(1, regs.len);
    const si = m.styleIndex(layout.model.refId(regs[0].style)).?;
    try std.testing.expectEqualStrings("Label", api.model().nameOf(m.styles.items[si]));
}

test "Select boundaries: a track's whole outline, all its rows, is its boundary; a row holding content is one within it, an empty row none" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    // Three rows of 6 mm down from `o`, 60 mm long: the first two hold
    // content, the third is empty. Pointed at 15 mm along, clear of the
    // selected track's drag points (its corners and mid-sides).
    const o = try api.addTextTrack();
    try r.frames(2);
    try r.key(.escape, .none);
    api.setBoundaryMode(true);
    defer api.setBoundaryMode(false);
    // Just below the third (empty) row, outside: the track.
    try r.clickAt(api.screenOf(o.x + 15, o.y - 30 + 11.6).?);
    try std.testing.expectEqualStrings("region", api.contextName());
    // Inside the empty row, near the track's bottom: still the track.
    try r.clickAt(api.screenOf(o.x + 15, o.y - 30 + 12.4).?);
    try std.testing.expectEqualStrings("region", api.contextName());
    // Just above the first row, outside: the track (its top is shared).
    try r.key(.escape, .none);
    try r.clickAt(api.screenOf(o.x + 15, o.y - 30 + 30.4).?);
    try std.testing.expectEqualStrings("region", api.contextName());
    // Just inside the first row: the row.
    try r.key(.escape, .none);
    try r.clickAt(api.screenOf(o.x + 15, o.y - 30 + 29.6).?);
    try std.testing.expectEqualStrings("row", api.contextName());
}

test "a construction line chosen, then K: H holds it horizontal; its distance from the origin by Constrain, and by K, D" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try wideView(&r);
    try r.press("tool.construction-line");
    try r.clickAt(api.screenOf(60, 10).?);
    try r.clickAt(api.screenOf(140, 50).?);
    try r.key(.escape, .none);
    try std.testing.expect(@abs(layout.model.measure.degOf(api.guides()[0].angle)) > 1);
    // Chosen with Select boundaries, a click near it.
    try r.clickAt(api.screenOf(100, 80).?);
    try r.key(.b, .none);
    try r.clickAt(api.screenOf(100, 31).?);
    try std.testing.expectEqualStrings("guide", api.contextName());
    try r.key(.k, .none);
    try r.frames(2);
    try r.key(.h, .none);
    try r.frames(2);
    try std.testing.expectApproxEqAbs(0, layout.model.measure.degOf(api.guides()[0].angle), 1e-9);
    const y0 = api.guideAt(0).y;
    {
        // Nothing chosen (with the line chosen, K opens its pop-up instead).
        try r.clickAt(api.screenOf(100, 80).?);
        // Constrain: the line first, then the canvas's origin line (y = 0).
        try r.press("tool.constrain");
        try r.clickAt(api.screenOf(100, y0).?);
        try r.clickAt(api.screenOf(100, 0).?);
        try r.frames(2);
        // The prompt opens on its distance now (20 mm): 35 typed, applied.
        try dvui.testing.pressKey(.a, .lcontrol);
        try r.frames(1);
        try dvui.testing.writeText("35");
        try r.frames(1);
        try r.key(.enter, .none);
        try r.frames(3);
        try std.testing.expectEqual(1, api.model().constraints.items.len);
        try std.testing.expectApproxEqAbs(35, api.guideAt(0).y, 1e-9);
        try r.run("edit.undo");
        try r.frames(2);
        try r.key(.escape, .none);
        try r.clickAt(api.screenOf(100, y0 + 1).?);
    }
    // K again: Distance from…, then the canvas's origin line.
    try r.key(.k, .none);
    try r.frames(2);
    try r.key(.d, .none);
    try r.frames(2);
    try r.clickAt(api.screenOf(100, 0).?);
    try r.frames(2);
    try dvui.testing.pressKey(.a, .lcontrol);
    try r.frames(1);
    try dvui.testing.writeText("30");
    try r.frames(1);
    try r.key(.enter, .none);
    try r.frames(3);
    try std.testing.expect(y0 != 30);
    try std.testing.expectApproxEqAbs(30, api.guideAt(0).y, 1e-9);
}

test "File, Import figure: an SVG's drawing a figure in the Browser's Figures, its properties shown; renamed, removed, the removal undone" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try r.frames(2);
    const i = api.importFigureFile("examples/figures/caps-and-joins.svg").?;
    try r.frames(2);
    try std.testing.expectEqualStrings("figure_def", api.contextName());
    var names = try api.figureNames(std.testing.allocator);
    try std.testing.expectEqualStrings("capsAndJoins", names[i]);
    std.testing.allocator.free(names);
    try r.field("figure.name", "Samples");
    names = try api.figureNames(std.testing.allocator);
    try std.testing.expectEqualStrings("Samples", names[i]);
    std.testing.allocator.free(names);
    try r.press("figure.remove-figure");
    try std.testing.expectEqualStrings("figures", api.contextName());
    names = try api.figureNames(std.testing.allocator);
    try std.testing.expectEqual(0, names.len);
    std.testing.allocator.free(names);
    try r.key(.z, .lcontrol);
    names = try api.figureNames(std.testing.allocator);
    try std.testing.expectEqual(1, names.len);
    std.testing.allocator.free(names);
}

test "columns chosen, then K: W equal widths, G gaps, T tops from a construction line; a removed column takes its own with it, in the same step, and undo brings both back" {
    var r = try Run.start(@src());
    defer r.stop();
    api.openNamed("columns-free");
    try r.frames(3);
    const cols = [_][]const u8{ "Panel.Column1", "Panel.Column2", "Panel.Column3" };
    try std.testing.expect(api.chooseAll(&cols));
    try r.frames(2);
    // W: one set of peers, as wide as the first chosen (48 mm).
    try r.key(.k, .none);
    try r.frames(2);
    try r.key(.w, .none);
    try r.frames(3);
    try std.testing.expectEqual(1, api.constraintCount());
    for (cols) |c| try std.testing.expectApproxEqAbs(48, api.boxAt(c).?.width(), 1e-6);
    // G: 7 mm gaps, in order across.
    try std.testing.expect(api.chooseAll(&cols));
    try r.key(.k, .none);
    try r.frames(2);
    try r.key(.g, .none);
    try r.frames(2);
    try dvui.testing.pressKey(.a, .lcontrol);
    try r.frames(1);
    try dvui.testing.writeText("7");
    try r.frames(1);
    try r.key(.enter, .none);
    try r.frames(3);
    try std.testing.expectEqual(3, api.constraintCount());
    const b1 = api.boxAt(cols[0]).?;
    const b2 = api.boxAt(cols[1]).?;
    const b3 = api.boxAt(cols[2]).?;
    try std.testing.expectApproxEqAbs(7, b2.x0 - b1.x1, 1e-6);
    try std.testing.expectApproxEqAbs(7, b3.x0 - b2.x1, 1e-6);
    // T, then the horizontal construction line (at 175 on the canvas; the
    // panel's frame is 20 up): each top 12 mm below it.
    try std.testing.expect(api.chooseAll(&cols));
    try r.key(.k, .none);
    try r.frames(2);
    try r.key(.t, .none);
    try r.frames(2);
    try r.clickAt(api.screenOf(120, 175).?);
    try r.frames(2);
    try dvui.testing.pressKey(.a, .lcontrol);
    try r.frames(1);
    try dvui.testing.writeText("12");
    try r.frames(1);
    try r.key(.enter, .none);
    try r.frames(3);
    try std.testing.expectEqual(6, api.constraintCount());
    for (cols) |c| try std.testing.expectApproxEqAbs(175 - 20 - 12, api.boxAt(c).?.y1, 1e-6);
    // Column2 removed: its gaps and its top go; the equal widths stay,
    // Column1 and Column3 still peers.
    try r.select("Panel.Column2");
    try r.press("track.remove");
    try std.testing.expect(api.boxAt("Panel.Column2") == null);
    try std.testing.expectEqual(3, api.constraintCount());
    try r.run("edit.undo");
    try r.frames(2);
    try std.testing.expect(api.boxAt("Panel.Column2") != null);
    try std.testing.expectEqual(6, api.constraintCount());
}

test "equal widths are peers: the first chosen sets the width, then whichever is changed leads" {
    var r = try Run.start(@src());
    defer r.stop();
    api.openNamed("columns-free");
    try r.frames(3);
    const cols = [_][]const u8{ "Panel.Column2", "Panel.Column1", "Panel.Column3" };
    const w2 = api.boxAt(cols[0]).?.width();
    try std.testing.expect(api.chooseAll(&cols));
    try r.frames(2);
    try r.key(.k, .none);
    try r.frames(2);
    try r.key(.w, .none);
    try r.frames(3);
    try std.testing.expectEqual(1, api.constraintCount());
    for (cols) |c| try std.testing.expectApproxEqAbs(w2, api.boxAt(c).?.width(), 1e-6);
    // Column3's width typed: the others follow; then Column1's.
    for ([_][]const u8{ "Panel.Column3", "Panel.Column1" }, [_][]const u8{ "40", "33" }, [_]f64{ 40, 33 }) |c, typed, w| {
        const left = api.boxAt(c).?.x0;
        try r.select(c);
        try r.field("track.length", typed);
        try r.frames(2);
        for (cols) |o| try std.testing.expectApproxEqAbs(w, api.boxAt(o).?.width(), 1e-6);
        // Resized about its origin (its left edge).
        try std.testing.expectApproxEqAbs(left, api.boxAt(c).?.x0, 1e-6);
    }
    // Column2 removed: Column1 and Column3 still follow each other.
    try r.select("Panel.Column2");
    try r.press("track.remove");
    try std.testing.expectEqual(1, api.constraintCount());
    try r.select("Panel.Column3");
    try r.field("track.length", "50");
    try r.frames(2);
    try std.testing.expectApproxEqAbs(50, api.boxAt("Panel.Column1").?.width(), 1e-6);
}

test "K, M on a column: a reference dimension that follows and moves nothing" {
    var r = try Run.start(@src());
    defer r.stop();
    api.openNamed("columns-free");
    try r.frames(3);
    const cols = [_][]const u8{ "Panel.Column1", "Panel.Column2" };
    const before = api.boxAt(cols[1]).?;
    // M, then Column1's right edge and Column2's left: measured, not held.
    try std.testing.expect(api.chooseAll(cols[0..1]));
    try r.key(.k, .none);
    try r.frames(2);
    try r.key(.m, .none);
    try r.frames(2);
    const b1 = api.boxAt(cols[0]).?;
    try r.clickAt(api.screenOf(30 + b1.x1, 20 + (b1.y0 + b1.y1) / 2).?);
    try r.frames(2);
    try r.clickAt(api.screenOf(30 + before.x0, 20 + (before.y0 + before.y1) / 2).?);
    try r.frames(3);
    try std.testing.expectEqual(1, api.constraintCount());
    try std.testing.expect(!api.constraintAt(0).driving);
    try std.testing.expectApproxEqAbs(before.x0, api.boxAt(cols[1]).?.x0, 1e-9);
    // Picked, its lock: it holds what it measured, then only shows it.
    api.pickConstraint(0);
    try r.frames(2);
    try r.press("constraint.lock");
    try std.testing.expect(api.constraintAt(0).driving);
    try std.testing.expectApproxEqAbs(before.x0, api.boxAt(cols[1]).?.x0, 1e-9);
    try r.key(.l, .none);
    try std.testing.expect(!api.constraintAt(0).driving);
}

test "a click on a tile's text in a text flow edits that text, the caret where pressed (no Ctrl+> needed)" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    // The keyboard's key prototype, for tiles; the text sample's track,
    // set in a text style, the cursor in it.
    try openExample(&r, "PC keyboard");
    const o = try api.addTextTrack();
    try r.frames(2);
    // The cursor put at the first row's start by a click.
    try r.clickAt(api.screenOf(o.x + 0.5, o.y - 3).?);
    try std.testing.expect(api.flowCursor());
    // A tile typed at the cursor through the Tiles case, then text put in
    // its slot: the tile selected by its outline, Ctrl+> into its text.
    try chooseCase(&r, "Tiles");
    try typeTile(&r, 1);
    const tile = try std.testing.allocator.dupe(u8, api.lastTile().?);
    defer std.testing.allocator.free(tile);
    try r.key(.escape, .none);
    try r.clickAt(api.tileEdge(tile).?);
    try std.testing.expectEqualStrings(tile, api.contextTile().?);
    try r.key(.period, .lcontrol);
    try std.testing.expect(api.eqEditing());
    // What the slot reads already (its sheet's cell for the tile's
    // sequence number: the keyboard's first key's, "Esc").
    var before_buf: [64]u8 = undefined;
    const before = try std.fmt.bufPrint(&before_buf, "{s}", .{api.eqText() orelse ""});
    try dvui.testing.writeText("AB");
    try r.frames(2);
    // Out (Esc), and elsewhere: the text's track.
    try r.key(.escape, .none);
    try r.key(.escape, .none);
    try r.frames(2);
    try std.testing.expect(!api.eqEditing());
    // A plain click on its text, at its end: the slot's text edited, the
    // caret after B.
    const g = api.anySlotRect(tile).?;
    try r.clickAt(.{ .x = g.x + g.w - 1, .y = g.y + g.h / 2 });
    try std.testing.expect(api.eqEditing());
    try dvui.testing.writeText("C");
    try r.frames(2);
    var want_buf: [80]u8 = undefined;
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&want_buf, "{s}ABC", .{before}), api.eqText().?);
    // The same in Select boundaries, at its start.
    try r.key(.escape, .none);
    try r.key(.escape, .none);
    api.setBoundaryMode(true);
    defer api.setBoundaryMode(false);
    try r.frames(2);
    const g2 = api.anySlotRect(tile).?;
    try r.clickAt(.{ .x = g2.x + 1, .y = g2.y + g2.h / 2 });
    try std.testing.expect(api.eqEditing());
    try dvui.testing.writeText("Z");
    try r.frames(2);
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&want_buf, "Z{s}ABC", .{before}), api.eqText().?);
}

test "sketch tools of the kit: escape goes as far as its setting says; a run is one undo step; a drag escaped moves nothing" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try r.run("file.new-drawing");
    try r.frames(4);
    const at = struct {
        fn f(x: f64, y: f64) dvui.Point.Physical {
            return api.toScreen(.{ .x = x, .y = y }).?;
        }
    }.f;
    const S = struct {
        fn n() usize {
            return api.model().sketches.items[0].sketch.geometry.items.len;
        }
        fn end() [2]f64 {
            const p = api.model().sketches.items[0].sketch.point(.{ .geom = 3, .role = .end }) catch unreachable;
            return .{ p.x, p.y };
        }
    };
    const none = S.n();
    defer api.setEscape(.back);
    for ([_]api.Escape{ .back, .cancel, .deselect }, [_]usize{ 1, 0, 0 }, [_]bool{ true, true, false }) |how, left, on| {
        api.setEscape(how);
        api.chooseTool("bezier");
        try r.clickAt(at(10, 10));
        try r.clickAt(at(50, 10));
        try std.testing.expectEqual(2, api.toolClicks());
        try r.key(.escape, .none);
        try std.testing.expectEqual(left, api.toolClicks());
        try std.testing.expectEqual(on, api.toolOn());
        while (api.toolOn()) try r.key(.escape, .none);
        try std.testing.expectEqual(none, S.n());
    }
    api.chooseTool("bezier");
    for ([_][2]f64{ .{ 10, 10 }, .{ 50, 10 }, .{ 20, 30 }, .{ 40, 30 } }) |c| try r.clickAt(at(c[0], c[1]));
    try std.testing.expectEqual(none + 1, S.n());
    try std.testing.expectEqual(0, api.toolClicks());
    while (api.toolOn()) try r.key(.escape, .none);
    // A line under way: what it leaves free is in Properties before it is
    // in the document, and gone with it.
    const free = api.sketchShown().?.free.?;
    api.chooseTool("segment");
    try r.clickAt(at(-30, -10));
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = at(-10, -23) });
    try r.frames(3);
    try std.testing.expectEqual(none + 1, S.n());
    try std.testing.expectEqual(free + 4, api.sketchShown().?.free.?);
    while (api.toolOn()) try r.key(.escape, .none);
    try r.frames(2);
    try std.testing.expectEqual(free, api.sketchShown().?.free.?);
    // Its end taken hold of: escaped, then let go.
    const cw = dvui.currentWindow();
    const was = S.end();
    _ = try cw.addEventMouseMotion(.{ .pt = at(50, 10) });
    try r.frames(1);
    _ = try cw.addEventMouseButton(.left, .press);
    try r.frames(1);
    _ = try cw.addEventMouseMotion(.{ .pt = at(60, 0) });
    try r.frames(2);
    try std.testing.expectEqual(was, S.end());
    // (Properties reads the drag as it goes.)
    try std.testing.expect((try api.sketchShown().?.sketch.point(.{ .geom = 3, .role = .end })).x > was[0] + 5);
    try r.key(.escape, .none);
    _ = try cw.addEventMouseButton(.left, .release);
    try r.frames(2);
    try std.testing.expectEqual(was, S.end());
    try r.drag(at(50, 10), at(60, 0));
    try r.frames(2);
    try std.testing.expect(S.end()[0] > was[0] + 5);
    try r.run("edit.undo");
    try std.testing.expectEqual(was, S.end());
    try r.run("edit.undo");
    try std.testing.expectEqual(none, S.n());
}

test "sketch tools of the kit: accepting what is offered places it, and every tool goes on from there" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try r.run("file.new-drawing");
    try r.frames(4);
    const at = struct {
        fn f(x: f64, y: f64) dvui.Point.Physical {
            return api.toScreen(.{ .x = x, .y = y }).?;
        }
    }.f;
    const S = struct {
        fn sk() *const @TypeOf(api.model().sketches.items[0].sketch) {
            return &api.model().sketches.items[0].sketch;
        }
        fn n() usize {
            return sk().geometry.items.len;
        }
    };
    const none = S.n();
    // The origin accepted by key, the key pressed again (as one held down
    // is), the pointer moved off without a click, then the rest clicked.
    inline for (.{ "circle", "circle_2pt", "circle_3pt", "segment", "bezier", "arc_centre", "arc_3pt", "ellipse_centre", "ellipse_axis", "ellipse_arc", "rect_centre", "round_rect_centre", "slot", "arc_slot" }) |name| {
        errdefer std.debug.print("tool: {s}\n", .{name});
        api.chooseTool(name);
        _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = at(0, 0) });
        try r.frames(3);
        // (What only passes through it is on it, not joined.)
        const rim = comptime for (.{ "circle_2pt", "circle_3pt", "ellipse_axis" }) |x| {
            if (std.mem.eql(u8, name, x)) break true;
        } else false;
        for (0..2) |_| {
            try r.key(if (rim) .o else .c, .none);
            try std.testing.expectEqual(1, api.toolClicks());
        }
        try std.testing.expect(api.toolOn());
        for ([_][2]f64{ .{ 30, 8 }, .{ 12, 28 }, .{ -20, 25 }, .{ -28, -9 } }) |c| {
            try r.clickAt(at(c[0], c[1]));
            try r.frames(3);
            if (api.toolClicks() == 0) break;
        }
        try std.testing.expect(S.n() > none);
        try std.testing.expect(S.sk().constraints.items.len > 0);
        try std.testing.expect(api.toolOn());
        while (api.toolOn()) try r.key(.escape, .none);
        try r.run("edit.undo");
        try std.testing.expectEqual(none, S.n());
    }
    // Accepted and clicked there as well: one centre, not a circle of no size.
    api.chooseTool("circle");
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = at(0, 0) });
    try r.frames(3);
    try r.key(.c, .none);
    try r.clickAt(at(0, 0));
    try std.testing.expectEqual(1, api.toolClicks());
    try r.clickAt(at(30, 8));
    try r.frames(3);
    try std.testing.expect(S.n() > none);
    while (api.toolOn()) try r.key(.escape, .none);
    try r.run("edit.undo");
    try std.testing.expectEqual(none, S.n());
    // On a curve it can still go along it: kept to, off it or not.
    api.chooseTool("segment");
    try r.clickAt(at(-30, 20));
    try r.clickAt(at(30, 20));
    try r.frames(3);
    const with_line = S.n();
    api.chooseTool("circle");
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = at(-13, 20) });
    try r.frames(3);
    try r.key(.o, .none);
    try std.testing.expectEqual(0, api.toolClicks());
    try r.clickAt(at(10, 33));
    try std.testing.expectEqual(1, api.toolClicks());
    try r.clickAt(at(10, 60));
    try r.frames(3);
    try std.testing.expect(S.n() > with_line);
    for (S.sk().geometry.items[with_line..], with_line..) |g, i| if (g.kind == .circle) {
        const c = try S.sk().point(.{ .geom = @intCast(i), .role = .centre });
        try std.testing.expectApproxEqAbs(20, c.y, 1e-6);
        try std.testing.expectApproxEqAbs(10, c.x, 0.5);
    };
}

test "copy and paste in a sketch: elements by themselves, joined by C where they meet; a group's copies follow it; exploded, one is its own" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try r.run("file.new-drawing");
    try r.frames(4);
    const S = struct {
        fn at(x: f64, y: f64) dvui.Point.Physical {
            return api.toScreen(.{ .x = x, .y = y }).?;
        }
        fn sk() *const @TypeOf(api.model().sketches.items[0].sketch) {
            return &api.model().sketches.items[0].sketch;
        }
        fn n() usize {
            var k: usize = 0;
            for (sk().geometry.items) |g| k += @intFromBool(!g.removed);
            return k;
        }
        fn end(g: u32, role: anytype) @TypeOf(sk().point(undefined) catch unreachable) {
            return sk().point(.{ .geom = g, .role = role }) catch unreachable;
        }
        fn move(run: *Run, x: f64, y: f64) !void {
            _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = at(x, y) });
            try run.frames(4);
        }
    };
    const none = S.n();
    // An L: two lines from the origin's right, not joined by a click there.
    api.chooseTool("polyline");
    try r.clickAt(S.at(10, 10));
    try r.clickAt(S.at(30, 10));
    try r.clickAt(S.at(30, 20));
    try r.frames(3);
    while (api.toolOn()) try r.key(.escape, .none);
    try r.frames(2);
    const first: u32 = @intCast(none);
    try std.testing.expectEqual(none + 2, S.n());
    const a = S.end(first, .start);
    const b = S.end(first + 1, .end);

    // Copied by its start, pasted on its own end: joined there with C.
    try r.run("sketch.select-all");
    try S.move(&r, 10, 10);
    try r.key(.c, .lcontrol);
    try r.key(.v, .lcontrol);
    try std.testing.expect(api.toolOn());
    try S.move(&r, 30, 20);
    const before = S.sk().constraints.items.len;
    try r.key(.c, .none);
    try r.frames(4);
    try std.testing.expect(!api.toolOn());
    try std.testing.expectEqual(none + 4, S.n());
    try std.testing.expectEqual(before + 2, S.sk().constraints.items.len);
    const c = S.end(first + 3, .end);
    try std.testing.expectApproxEqAbs(b.x + (b.x - a.x), c.x, 1e-6);
    try std.testing.expectApproxEqAbs(b.y + (b.y - a.y), c.y, 1e-6);
    try r.run("edit.undo");
    try std.testing.expectEqual(none + 2, S.n());

    // Grouped, duplicated, turned a quarter with > and clicked down.
    try r.run("sketch.select-all");
    try r.key(.g, .lcontrol);
    try std.testing.expectEqual(@as(@TypeOf(S.sk().groups.list.items[0].kind), .plain), S.sk().groups.list.items[S.sk().groups.list.items.len - 1].kind);
    try S.move(&r, 10, 10);
    try r.key(.d, .lcontrol);
    try S.move(&r, 60, 10);
    for (0..6) |_| try r.key(.period, .none);
    try r.frames(3);
    try r.clickAt(S.at(60, 10));
    try r.frames(4);
    try std.testing.expectEqual(none + 4, S.n());
    const y = for (S.sk().symmetries.items) |*y| {
        if (!y.removed and y.linked != null) break y;
    } else return error.NotLinked;
    const image = for (y.images.items) |im| {
        if (im.of == first) break im.g;
    } else return error.NotLinked;
    const was = S.end(image, .end);
    try std.testing.expectApproxEqAbs(S.end(image, .start).x, was.x, 1e-6);
    // Its group's corner dragged: the copy follows.
    try r.key(.escape, .none);
    try r.drag(S.at(30, 20), S.at(30, 40));
    try r.frames(4);
    try std.testing.expect(@abs(S.end(first + 1, .end).y - b.y) > 5);
    const tall = S.end(first + 1, .end).y - S.end(first + 1, .start).y;
    const leg = for (y.images.items) |im| {
        if (im.of == first + 1) break im.g;
    } else unreachable;
    try std.testing.expectApproxEqAbs(tall, @abs(S.end(leg, .end).x - S.end(leg, .start).x), 1e-6);
    // Exploded: ordinary geometry, where it was.
    api.selectCurve(image);
    try r.run("edit.explode");
    try r.frames(2);
    try std.testing.expectEqual(none + 4, S.n());
    for (S.sk().symmetries.items) |q| try std.testing.expect(q.removed or q.linked == null);
    // Cut: gone in one step.
    try r.run("sketch.select-all");
    try r.run("edit.cut");
    try std.testing.expectEqual(none, S.n());
    try r.run("edit.undo");
    try std.testing.expectEqual(none + 4, S.n());
}

test "a guide for symmetric drawing: an 80 mm fan grill drawn in it, turned, unlinked, given other sections, deleted" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try r.run("file.new-drawing");
    try r.frames(4);
    const S = struct {
        fn at(x: f64, y: f64) dvui.Point.Physical {
            return api.toScreen(.{ .x = x, .y = y }).?;
        }
        const Sk = @TypeOf(api.model().sketches.items[0].sketch);
        fn sk() *const Sk {
            return &api.model().sketches.items[0].sketch;
        }
        /// Circles whose radius is near `rad`.
        fn circles(rad: f64) usize {
            var n: usize = 0;
            for (sk().geometry.items) |g| if (!g.removed and g.kind == .circle and @abs(sk().vars.items[g.kind.circle.r] - rad) < 0.6) {
                n += 1;
            };
            return n;
        }
    };
    // Its center on the origin, its size typed after.
    try r.key(.g, .none);
    try r.key(.g, .none);
    try std.testing.expectEqualStrings("guide", api.sketchToolName());
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = S.at(0, 0) });
    try r.frames(3);
    try r.key(.c, .none);
    try std.testing.expectEqual(1, api.toolClicks());
    try r.clickAt(S.at(38, 0.4));
    try r.frames(3);
    try std.testing.expectEqual(1, S.sk().symmetries.items.len);
    try r.field("guide.radius", "40");
    try r.frames(2);
    // The round-rect about it is square, whatever the pointer does.
    api.chooseTool("round_rect_centre");
    try r.clickAt(S.at(0, 0));
    try r.clickAt(S.at(40, 33));
    try r.clickAt(S.at(35.5, 35.5));
    try r.frames(3);
    try r.field("object.parameter.r", "4.25");
    try r.frames(2);
    const y = &S.sk().symmetries.items[0];
    try std.testing.expectEqual(8, y.whole.items.len);
    try std.testing.expectEqual(0, y.images.items.len);
    // A hole on a corner's center: four.
    api.chooseTool("circle");
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = S.at(35.75, 35.75) });
    try r.frames(3);
    try r.key(.c, .none);
    try std.testing.expectEqual(1, api.toolClicks());
    try r.clickAt(S.at(35.75, 30));
    try r.frames(3);
    while (api.toolOn()) try r.key(.escape, .none);
    const hole: u32 = for (S.sk().geometry.items, 0..) |g, i| {
        if (g.kind == .circle) break @intCast(i);
    } else return error.TestUnexpectedResult;
    _ = try api.act(.editSketch, .{ 0, .{ .constrain = .{ .kind = .{ .radius = .{ .g = hole, .value = 2.15 } } } } });
    try r.frames(3);
    try std.testing.expectEqual(4, S.circles(2.15));
    api.chooseTool("circle");
    // Rings about its center are not copied; a spoke is.
    for ([_]f64{ 10, 19, 28, 37 }) |ring| {
        try r.clickAt(S.at(0, 0));
        try r.clickAt(S.at(-ring, 0));
        try r.frames(3);
        // (Where it was clicked snaps.)
        const g: u32 = @intCast(for (0..S.sk().geometry.items.len) |k| {
            const i = S.sk().geometry.items.len - 1 - k;
            if (S.sk().geometry.items[i].kind == .circle) break i;
        } else return error.TestUnexpectedResult);
        _ = try api.act(.editSketch, .{ 0, .{ .constrain = .{ .kind = .{ .radius = .{ .g = g, .value = ring } } } } });
        _ = try api.act(.editSketch, .{ 0, .{ .unconstrain = @intCast(S.sk().constraints.items.len - 1) } });
        try std.testing.expectEqual(1, S.circles(ring));
    }
    api.chooseTool("segment");
    for ([_]f64{ 10, 37 }, 0..) |to, n| {
        _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = S.at(0, to) });
        try r.frames(3);
        try r.key(.o, .none);
        if (api.toolClicks() == n) try r.clickAt(S.at(0, to));
    }
    try r.frames(3);
    try std.testing.expectEqual(6, S.sk().symmetries.items[0].images.items.len);
    while (api.toolOn()) try r.key(.escape, .none);
    try std.testing.expect(api.saveNow("/tmp/graven-gui-test/fan-grill.gnf"));
    try r.frames(6);
    // Turned by its end, all of it goes, with nothing in conflict.
    const line = S.sk().symmetries.items[0].guide.?;
    try r.clickAt(S.at(-60, -50));
    try r.drag(S.at(40, 0), S.at(35, 18));
    try r.frames(4);
    const f = layout.model.sketch_.guide.frame(S.sk(), &S.sk().symmetries.items[0]).?;
    try std.testing.expect(f.dir > 0.3 and f.dir < 0.7);
    {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const an = try @constCast(S.sk()).analyse(std.testing.allocator, arena.allocator());
        try std.testing.expectEqual(0, an.conflicting.len);
    }
    try r.run("edit.undo");
    // One copy let go; the rest stay.
    try r.clickAt(S.at(-35.75, 33.6));
    try r.press("guide.unlink");
    try r.frames(2);
    try std.testing.expectEqual(5, S.sk().symmetries.items[0].images.items.len);
    try std.testing.expectEqual(4, S.circles(2.15));
    try r.press("guide.choose");
    try r.frames(2);
    // Six sections: the square doesn't fit.
    try r.field("guide.sections", "6");
    try r.frames(2);
    try std.testing.expect(layout.model.sketch_.guide.misfit(S.sk(), &S.sk().symmetries.items[0], S.sk().symmetries.items[0].whole.items[0]));
    try r.run("edit.undo");
    // Off, what is drawn is drawn once.
    try r.clickAt(S.at(-35.75, -33.6));
    try r.press("guide.choose");
    try r.frames(2);
    try r.press("guide.on");
    try r.frames(2);
    const copies = S.sk().symmetries.items[0].images.items.len;
    const drawn = S.sk().geometry.items.len;
    api.chooseTool("circle");
    try r.clickAt(S.at(20, 10));
    try r.clickAt(S.at(30, 10));
    try r.frames(6);
    while (api.toolOn()) try r.key(.escape, .none);
    try std.testing.expect(S.sk().geometry.items.len > drawn);
    try std.testing.expectEqual(copies, S.sk().symmetries.items[0].images.items.len);
    // Deleted, its drawing stays.
    try r.clickAt(S.at(40, 0));
    try r.key(.delete, .none);
    try r.frames(3);
    try std.testing.expect(S.sk().geometry.items[line].removed);
    try std.testing.expectEqual(4, S.circles(2.15));
}

test "keys while drawing: + and - size it, [ and ] count, < and > turn; not drawing, they are the view's" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try r.run("file.new-drawing");
    try r.frames(4);
    const S = struct {
        fn at(x: f64, y: f64) dvui.Point.Physical {
            return api.toScreen(.{ .x = x, .y = y }).?;
        }
        const Sk = @TypeOf(api.model().sketches.items[0].sketch);
        fn sk() *const Sk {
            return &api.model().sketches.items[0].sketch;
        }
    };
    const none = S.sk().geometry.items.len;
    // A circle larger, then smaller, than where the pointer is.
    api.chooseTool("circle");
    try r.clickAt(S.at(0, 0));
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = S.at(20.3, 0) });
    try r.frames(3);
    const zoom = S.at(1, 0).x - S.at(0, 0).x;
    for (0..3) |_| try r.key(.equal, .none);
    try r.frames(2);
    const p = S.at(20.3, 0);
    try r.clickAt(p);
    try r.frames(3);
    const c = S.sk().geometry.items[none].kind.circle;
    const big = S.sk().vars.items[c.r];
    try std.testing.expect(big > 20.31 and big < 30);
    try std.testing.expectEqual(zoom, S.at(1, 0).x - S.at(0, 0).x);
    // A polygon: two sides more, turned to a whole 15 degrees.
    try r.key(.escape, .none);
    api.chooseTool("polygon");
    const sides = @import("sketch/tools.zig").options.sides;
    try r.key(.right_bracket, .none);
    try r.clickAt(S.at(-40, -30));
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = S.at(-30, -28) });
    try r.frames(3);
    try r.key(.right_bracket, .none);
    try r.key(.period, .lshift);
    try r.key(.minus, .none);
    try r.frames(2);
    const from = S.sk().geometry.items.len;
    try r.clickAt(S.at(-30, -28));
    try r.frames(3);
    var edges: usize = 0;
    for (S.sk().geometry.items[from..]) |g| if (g.kind == .segment and !g.construction) {
        edges += 1;
    };
    try std.testing.expectEqual(sides + 2, edges);
    @import("sketch/tools.zig").options.sides = sides;
    // Nothing being drawn, + zooms.
    while (api.toolOn()) try r.key(.escape, .none);
    try r.key(.equal, .none);
    try r.frames(3);
    try std.testing.expect(S.at(1, 0).x - S.at(0, 0).x > zoom);
}

test "geometry tools under G: the keys choose, a digit the variant, the next key is the tool's; Escape leaves" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try r.run("file.new-drawing");
    try r.frames(4);
    const none = api.model().sketches.items[0].sketch.geometry.items.len;
    // A digit alone chooses nothing.
    try r.key(.five, .none);
    try std.testing.expect(!api.toolOn());
    // Shared with FreeCAD, and a key the choice does not know waits.
    const K = dvui.enums.Key;
    for ([_]struct { []const K, []const u8 }{
        .{ &.{ .g, .c }, "circle" },             .{ &.{ .g, .three, .c }, "circle_3pt" },
        .{ &.{ .g, .c, .three }, "circle_3pt" }, .{ &.{ .g, .l }, "segment" },
        .{ &.{ .g, .e, .e }, "ellipse_centre" }, .{ &.{ .g, .semicolon, .v }, "rect_centre" },
        .{ &.{ .g, .s, .two }, "arc_slot" },     .{ &.{ .g, .f, .c }, "chamfer" },
        .{ &.{ .g, .q }, "extend" },             .{ &.{ .g, .p, .six }, "polygon" },
        .{ &.{ .g, .j, .three }, "offset" },     .{ &.{.f}, "none" },
        .{ &.{ .g, .escape }, "none" },          .{ &.{ .g, .f, .escape, .c }, "none" },
    }) |x| {
        errdefer std.debug.print("{any} for {s}, not {s}\n", .{ x[0], x[1], api.sketchToolName() });
        for (x[0]) |k| try r.key(k, .none);
        try std.testing.expectEqualStrings(x[1], api.sketchToolName());
        while (api.toolOn()) try r.key(.escape, .none);
    }
    // The button for G, clicked, does as G does; again, it leaves.
    try r.press("ribbon.first-key");
    try r.key(.l, .none);
    try std.testing.expectEqualStrings("segment", api.sketchToolName());
    while (api.toolOn()) try r.key(.escape, .none);
    try r.press("ribbon.first-key");
    try r.press("ribbon.first-key");
    try r.key(.l, .none);
    try std.testing.expect(!api.toolOn());
    // G C, then C at once joins the centre to the origin; a rim finishes it.
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = api.toScreen(.{ .x = 0, .y = 0 }).? });
    try r.key(.g, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try r.key(.c, .none);
    try std.testing.expectEqual(1, api.toolClicks());
    try r.clickAt(api.toScreen(.{ .x = 30, .y = 8 }).?);
    try r.frames(3);
    try std.testing.expect(api.model().sketches.items[0].sketch.geometry.items.len > none);
}

test "sketch tools of the kit: of what is boxed only the lines kept, made parallel in one undo step, taken off again" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try r.run("file.new-drawing");
    try r.frames(4);
    const at = struct {
        fn f(x: f64, y: f64) dvui.Point.Physical {
            return api.toScreen(.{ .x = x, .y = y }).?;
        }
    }.f;
    const S = struct {
        fn n() usize {
            return api.model().sketches.items[0].sketch.constraints.items.len;
        }
    };
    for ([_][4]f64{ .{ 10, 10, 50, 16 }, .{ 10, 20, 50, 23 }, .{ 10, 30, 50, 38 } }) |l| {
        api.chooseTool("segment");
        try r.clickAt(at(l[0], l[1]));
        try r.clickAt(at(l[2], l[3]));
        while (api.toolOn()) try r.key(.escape, .none);
    }
    api.chooseTool("circle");
    try r.clickAt(at(75, 25));
    try r.clickAt(at(80, 25));
    while (api.toolOn()) try r.key(.escape, .none);
    const none = S.n();
    try r.drag(at(3, 3), at(90, 50));
    try r.frames(3);
    try r.press("sketch.only.lines");
    try r.frames(2);
    try r.press("sketch.constrain.parallel");
    try r.frames(2);
    // One set, a member for each line.
    try std.testing.expectEqual(none + 3, S.n());
    try r.run("edit.undo");
    try std.testing.expectEqual(none, S.n());
    try r.run("edit.redo");
    try std.testing.expectEqual(none + 3, S.n());
    // Still selected: pressed again, it is taken off.
    try r.press("sketch.constrain.parallel");
    try r.frames(2);
    try std.testing.expectEqual(none, S.n());
    // Of one length, the lowest leading: another of them dimensioned only
    // informs; the leader's constrains, until it is unlocked.
    try r.press("sketch.constrain.equal");
    try r.frames(2);
    try r.key(.escape, .none);
    try r.clickAt(at(20, 11.5));
    try r.frames(2);
    try r.press("sketch.set.lead");
    try r.frames(2);
    try r.key(.escape, .none);
    const cons = struct {
        fn last() @TypeOf(api.model().sketches.items[0].sketch.constraints.getLast()) {
            return api.model().sketches.items[0].sketch.constraints.getLast();
        }
    };
    try r.drag(at(3, 27), at(60, 45));
    try r.frames(2);
    try r.key(.d, .none);
    try r.frames(2);
    try std.testing.expectEqual(none + 4, S.n());
    try std.testing.expect(!cons.last().driving);
    try r.press("sketch.dimension.lock");
    try r.frames(2);
    try std.testing.expect(!cons.last().driving);
    try r.key(.escape, .none);
    try r.drag(at(3, 3), at(60, 18));
    try r.frames(2);
    try r.key(.d, .none);
    try r.frames(2);
    try std.testing.expect(cons.last().driving);
}

test "sketch values typed: the values box and a dimension read units, + and % as every field does; leaving the dimension takes it, Esc does not" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try r.run("file.new-drawing");
    try r.frames(4);
    const at = struct {
        fn f(x: f64, y: f64) dvui.Point.Physical {
            return api.toScreen(.{ .x = x, .y = y }).?;
        }
    }.f;
    const S = struct {
        fn sk() *const @TypeOf(api.model().sketches.items[0].sketch) {
            return &api.model().sketches.items[0].sketch;
        }
        fn length() f64 {
            const g: u32 = @intCast(sk().geometry.items.len - 1);
            const a = sk().point(.{ .geom = g, .role = .start }) catch unreachable;
            const b = sk().point(.{ .geom = g, .role = .end }) catch unreachable;
            return std.math.hypot(b.x - a.x, b.y - a.y);
        }
        fn type_(run: *Run, text: []const u8) !void {
            try dvui.testing.writeText(text);
            try run.frames(2);
        }
    };
    // A segment an inch long: Tab to the box, Tab to its length.
    api.chooseTool("segment");
    try r.clickAt(at(10, 10));
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = at(30, 20) });
    try r.frames(2);
    try r.key(.tab, .none);
    try r.key(.tab, .none);
    try S.type_(&r, "1in");
    try r.key(.enter, .none);
    try r.frames(3);
    try std.testing.expectApproxEqAbs(25.4, S.length(), 1e-6);
    while (api.toolOn()) try r.key(.escape, .none);
    // Chosen, half as long again: "+50%" in its length (x, y, then it).
    const g: u32 = @intCast(S.sk().geometry.items.len - 1);
    const a = try S.sk().point(.{ .geom = g, .role = .start });
    const b = try S.sk().point(.{ .geom = g, .role = .end });
    try r.clickAt(at(a.x * 0.7 + b.x * 0.3, a.y * 0.7 + b.y * 0.3));
    try r.frames(2);
    for (0..4) |_| try r.key(.tab, .none);
    try S.type_(&r, "+50%");
    try r.key(.enter, .none);
    try r.frames(3);
    try std.testing.expectApproxEqAbs(38.1, S.length(), 1e-6);
    // Dimensioned: opened with its value, "+1in" added by Enter.
    while (api.sketchBoxActive()) try r.key(.escape, .none);
    try r.key(.d, .none);
    try r.frames(4);
    const cons = S.sk().constraints.items.len;
    try r.key(.a, .lcontrol);
    try S.type_(&r, "+1in");
    try r.key(.enter, .none);
    try r.frames(3);
    try std.testing.expectEqual(cons, S.sk().constraints.items.len);
    try std.testing.expectApproxEqAbs(63.5, S.length(), 1e-6);
    // Opened again: Esc leaves it; a press elsewhere takes what is typed.
    for ([_]bool{ false, true }, [_]f64{ 63.5, 20 }) |leave, want| {
        api.openDimension(@intCast(cons - 1));
        try r.frames(4);
        try r.key(.a, .lcontrol);
        try S.type_(&r, "20");
        if (leave) try r.clickAt(at(-30, -30)) else try r.key(.escape, .none);
        try r.frames(3);
        try std.testing.expect(!api.dimensionOpen());
        try std.testing.expectApproxEqAbs(want, S.length(), 1e-6);
    }
    // A parameter's line: taken when it is left, refused with its reason.
    try typeInto(&r, "sketch.parameters.line", "wide");
    try r.clickAt(at(-30, -30));
    try r.frames(6);
    try std.testing.expectEqual(0, S.sk().params.items.len);
    try std.testing.expect(std.mem.indexOf(u8, api.statusText(), "Write a parameter as name = expression") != null);
    try typeInto(&r, "sketch.parameters.line", "wide = 12");
    try r.clickAt(at(-30, -30));
    try r.frames(3);
    try std.testing.expectEqual(1, S.sk().params.items.len);
    try std.testing.expectEqualStrings("12", S.sk().params.items[0].expr);
}

test "a cell being typed in: taken when its sheet is left for another view; two sheets side by side keep what is chosen" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    sheet_view.newWorksheet();
    try r.frames(3);
    const m = api.model();
    const left = m.sheets.items[0].id;
    const first = api.activeIndex();
    const canvas: u8 = for (0..16) |v| {
        if (v != first and api.tabRect(@intCast(v)) != null) break @intCast(v);
    } else unreachable;
    const Cell = struct {
        fn at(id: layout.model.ObjectId, row: usize, col: usize) dvui.Point.Physical {
            const b = api.cellRect(id, row, col).?;
            return .{ .x = b.x + b.w / 2, .y = b.y + b.h / 2 };
        }
        fn text(id: layout.model.ObjectId, row: usize, col: usize) []const u8 {
            return api.model().sheets.items[api.model().sheetIndex(id).?].gridCell(row, col);
        }
    };
    try r.clickAt(Cell.at(left, 1, 1));
    try dvui.testing.writeText("12");
    try r.frames(2);
    try std.testing.expectEqualStrings("", Cell.text(left, 1, 1));
    const steps = api.history().stepCount();
    const tab = api.tabRect(canvas).?;
    try r.clickAt(.{ .x = tab.x + tab.w * 0.6, .y = tab.y + tab.h / 2 });
    try r.frames(2);
    try std.testing.expectEqual(canvas, api.activeIndex());
    try std.testing.expectEqualStrings("12", Cell.text(left, 1, 1));
    try std.testing.expectEqual(steps + 1, api.history().stepCount());
    // Another sheet beside it: each cell typed is taken when the other
    // sheet is pressed, and not before.
    sheet_view.newWorksheet();
    try r.frames(3);
    const right = api.model().sheets.items[1].id;
    try r.run("views.move-tab");
    try r.frames(4);
    const t = api.tabRect(first).?;
    try r.clickAt(.{ .x = t.x + t.w * 0.6, .y = t.y + t.h / 2 });
    try r.frames(4);
    try r.clickAt(Cell.at(left, 2, 1));
    try r.frames(3);
    try std.testing.expectEqual(2, app_doc.sheet_sel.row);
    try dvui.testing.writeText("34");
    try r.frames(3);
    try std.testing.expectEqualStrings("", Cell.text(left, 2, 1));
    try r.clickAt(Cell.at(right, 1, 0));
    try r.frames(3);
    try std.testing.expectEqualStrings("34", Cell.text(left, 2, 1));
    try std.testing.expectEqualStrings("", Cell.text(right, 2, 1));
}

test "Delete sketch: a new drawing's sketch removed with its own space, its tab closed" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    try r.run("file.new-drawing");
    try r.frames(4);
    const m = api.model();
    try std.testing.expectEqual(2, m.spaces.items.len);
    try std.testing.expectEqual(1, m.sketches.items.len);
    try std.testing.expectEqual(1, api.shownSpace());
    // The canvas's tab shown (the sketch's left open behind it), the
    // sketch chosen as in the Browser.
    try r.run("views.next");
    try r.frames(2);
    try std.testing.expectEqual(0, api.shownSpace());
    try r.select(api.model().nameOf(m.sketches.items[0]));
    try r.press("sketch.delete-sketch");
    try r.frames(4);
    try std.testing.expectEqual(1, m.spaces.items.len);
    try std.testing.expectEqual(0, m.sketches.items.len);
    try std.testing.expectEqual(0, api.shownSpace());
    // Undone: the sketch and its space are back.
    try r.run("edit.undo");
    try std.testing.expectEqual(2, m.spaces.items.len);
    try std.testing.expectEqual(1, m.sketches.items.len);
}

test "fab tile: a layer made from one kind of tile, chosen in the HP-15C keys' Fabrication layers" {
    var r = try Run.start(@src());
    defer r.stop();
    api.openNamed("hp15c");
    try r.frames(3);
    const m = api.model();
    const pi = for (m.panels.items, 0..) |p, i| {
        if (std.mem.eql(u8, m.nameOf(p), "HP-15C keys")) break i;
    } else return error.NoKeys;
    try r.select("\"HP-15C keys\"");
    try r.frames(2);
    try r.choose("panel.fab.layer.2.tile", "g key");
    const layers = &m.panels.items[pi].part.fab.layers;
    try std.testing.expectEqual(layout.model.refId(layers.*[2].source.prototype), layout.model.refId(layers.*[1].source.prototype));
    try r.choose("panel.fab.layer.1.from", "one kind of tile");
    try std.testing.expect(layers.*[0].source == .prototype);
}

test "fab ink: a sketch panel's ink and solid fills are layers' sources, made in 3MF; chosen in its Fabrication layers" {
    var r = try Run.start(@src());
    defer r.stop();
    api.openNamed("sketch-fab");
    const pi = 0;
    try r.frames(3);
    const m = api.model();
    const name = api.model().nameOf(m.panels.items[pi]);
    var path_buf: [256]u8 = undefined;
    try r.select(try std.fmt.bufPrint(&path_buf, "\"{s}\"", .{name}));
    try r.frames(2);
    // The ink layer (the fourth) taken from text and back, then from one
    // drawing.
    try r.choose("panel.fab.layer.4.from", "text");
    try std.testing.expect(m.panels.items[pi].part.fab.layers[3].source == .text);
    try r.choose("panel.fab.layer.4.from", "line art's ink");
    try std.testing.expect(m.panels.items[pi].part.fab.layers[3].source == .ink);
    const drawing = for (m.panels.items[pi].content.art.items) |pa| {
        if (pa.sketch_ink and !pa.cutout) break pa.name;
    } else return error.NoInk;
    try r.choose("panel.fab.layer.4.line-art", drawing);
    try std.testing.expectEqualStrings(drawing, m.panels.items[pi].part.fab.layers[3].source.ink);

    // The plan: the ring's dashes and edges inlaid black, the red fill round
    // the hole inlaid red.
    const a = std.heap.c_allocator;
    const io = std.testing.io;
    const font = try std.Io.Dir.cwd().readFileAlloc(io, "examples/fonts/Inter-Medium.otf", a, .limited(64 << 20));
    defer a.free(font);
    const face = try layout.Face.init(a, font, 0);
    defer face.deinit();
    const faces = [_]*layout.Face{face};
    var labels: layout.Labels = .init(a, &faces);
    defer labels.deinit();
    var placed = try layout.solve(a, m, .{ .panel = pi }, &labels);
    defer placed.deinit();
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const plan = try layout.fab.plan(arena.allocator(), m, pi, &placed, &faces);
    var ink_pieces: usize = 0;
    var fill_area: f64 = 0;
    for (plan.steps) |st| if (st.op == .add) {
        const src = m.panels.items[pi].part.fab.layers[st.layer].source;
        if (src == .ink) ink_pieces += st.pieces.len;
        if (src == .fills) for (st.pieces) |pc| {
            fill_area += @abs(pc.signedArea());
        };
    };
    try std.testing.expect(ink_pieces > 0);
    // The ring (r 7) less the hole (r 3.5): π (49 - 12.25).
    try std.testing.expectApproxEqAbs(std.math.pi * (49.0 - 12.25), fill_area, 0.01);
    const made = (try panel3mf(a, m, name, face)) orelse return error.NoLayers;
    defer a.free(made);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = scratch ++ "/sketch-fab.3mf", .data = made });
    try saveAs(&r, scratch ++ "/sketch-fab.gnf");
}

test "paragraph rules: a heading given a rule above and below in Properties, drawn as its pens' ink" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    const o = try api.addTextTrack();
    try r.frames(2);
    // A heading typed before the text, ended by Enter; the cursor put back in it.
    try r.clickAt(api.screenOf(o.x + 0.5, o.y - 3).?);
    try dvui.testing.writeText("Paragraph rules");
    try r.key(.enter, .none);
    try r.frames(2);
    try r.clickAt(api.screenOf(o.x + 0.5, o.y - 3).?);
    try r.choose("paragraph.rule-above", "New solid pen");
    try r.field("paragraph.rule-above-weight", "1.5pt");
    try r.choose("paragraph.rule-below", "New dashed pen");
    try r.choose("paragraph.rule-below-length", "Under the text");
    try r.field("paragraph.rule-below-offset", "1mm");
    try r.field("paragraph.space-after", "6");
    try r.frames(3);
    const m = api.model();
    var ruled: ?layout.model.ParagraphStyle = null;
    for (m.paragraph_styles.items) |ps| if (ps.rule_above.on()) {
        ruled = ps.*;
    };
    const ps = ruled orelse return error.NoRuledStyle;
    try std.testing.expect(ps.rule_below.on());
    try std.testing.expectEqual(layout.model.RuleLength.text, ps.rule_below.length);
    var buf: [16]u8 = undefined;
    try std.testing.expectEqualStrings("1.5pt", ps.rule_above.weight.?.format(&buf));
    try std.testing.expectEqualStrings("1mm", ps.rule_below.offset.format(&buf));
    try std.testing.expectEqual(@as(usize, 2), api.placedRules());
    try saveAs(&r, scratch ++ "/rules.gnf");
}

test "a new text layout's flow starts from the template chosen in the Add tracks options" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    // A new part, started with a canvas.
    try r.key(.c, .none);
    try r.frames(2);
    const m = api.model();
    // The first text layout: the Default template, made with it.
    try r.run("tool.layout-single-track");
    try r.drag(api.screenOf(20, 120).?, api.screenOf(140, 121).?);
    try r.frames(2);
    try std.testing.expectEqual(1, m.templates.items.len);
    // Its flow at 18 pt, saved as a template of its own.
    try r.field("flow-style.size", "18");
    try r.press("flow-style.save-as-template");
    try r.frames(2);
    try std.testing.expectEqual(2, m.templates.items.len);
    const saved = m.templates.items[1].*;
    // The next one made from it, chosen in the tool's options.
    try r.key(.escape, .none);
    try r.run("tool.layout-single-track");
    try r.frames(2);
    try r.choose("tool.add-tracks.template", api.model().nameOf(saved));
    try r.drag(api.screenOf(20, 80).?, api.screenOf(140, 81).?);
    try r.frames(2);
    const fl = m.flows.items[m.flows.items.len - 1];
    try std.testing.expect(layout.model.refId(fl.template) == saved.id);
    try std.testing.expect(fl.style.eql(saved.text));
    // And the tool remembers it for the next.
    try r.key(.escape, .none);
    try r.run("tool.layout-single-track");
    try r.drag(api.screenOf(20, 40).?, api.screenOf(140, 41).?);
    try r.frames(2);
    try std.testing.expect(layout.model.refId(m.flows.items[m.flows.items.len - 1].template) == saved.id);
}

test "writing: typing one step, each thing done at the caret one; a cell takes what is pasted; an equation left empty goes" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    const m = api.model();
    try r.run("tool.layout-single-track");
    try r.drag(api.screenOf(20, 120).?, api.screenOf(140, 121).?);
    try r.frames(2);
    try r.key(.escape, .none);
    try r.cursor(m.nameOf(m.flows.items[m.flows.items.len - 1]), 0);
    // (Looked up each time: undo makes the document's objects again.)
    const items = struct {
        fn of(model: *const layout.model.Model) []const layout.model.Item {
            return model.flows.items[model.flows.items.len - 1].items.items;
        }
    }.of;
    for ("one two") |c| {
        try dvui.testing.writeText(&.{c});
        try r.frames(1);
    }
    try std.testing.expectEqualStrings("one two", items(m)[0].what.run.content);
    // Chosen and typed over, with the typing after it: one step.
    try r.run("text.select.all");
    try dvui.testing.writeText("x");
    try r.frames(2);
    try std.testing.expectEqualStrings("x", items(m)[0].what.run.content);
    try r.run("edit.undo");
    try std.testing.expectEqualStrings("one two", items(m)[0].what.run.content);
    // A table: its first cell typed in, and pasted into.
    try r.cursor(m.nameOf(m.flows.items[m.flows.items.len - 1]), 1);
    try r.run("text.insert-table");
    const table = struct {
        fn of(its: []const layout.model.Item) ?layout.model.FlowTable {
            for (its) |it| if (it.what == .table) return it.what.table;
            return null;
        }
    }.of;
    try dvui.testing.writeText("a");
    try r.frames(1);
    dvui.clipboardTextSet("b\nc");
    try r.run("text.edit.paste");
    try std.testing.expectEqualStrings("ab c", table(items(m)).?.cells[0]);
    try r.key(.tab, .none);
    try dvui.testing.writeText("d");
    try r.frames(1);
    try std.testing.expectEqualStrings("d", table(items(m)).?.cells[1]);
    try r.run("edit.undo");
    try std.testing.expectEqualStrings("", table(items(m)).?.cells[1]);
    try r.run("edit.undo");
    try std.testing.expectEqualStrings("a", table(items(m)).?.cells[0]);
    // An equation, left with nothing in it.
    try r.cursor(m.nameOf(m.flows.items[m.flows.items.len - 1]), 1);
    const before = items(m).len;
    try r.run("canvas.flow.edit-equation");
    try std.testing.expect(api.eqEditing());
    try std.testing.expectEqual(before + 1, items(m).len);
    try r.key(.escape, .none);
    try std.testing.expect(!api.eqEditing());
    try std.testing.expectEqual(before, items(m).len);
}

test "the flow editor's caret goes by the lines shown there: Home, End, and Up and Down keeping its column" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    const m = api.model();
    try r.run("tool.layout-single-track");
    try r.drag(api.screenOf(20, 120).?, api.screenOf(140, 121).?);
    try r.frames(2);
    try r.key(.escape, .none);
    try r.cursor(m.nameOf(m.flows.items[m.flows.items.len - 1]), 0);
    // Two long paragraphs, some of it bold, a short one between.
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(std.testing.allocator);
    for (0..14) |_| try text.appendSlice(std.testing.allocator, "one two three four five six seven eight nine ten ");
    try text.appendSlice(std.testing.allocator, "\nshort\n");
    for (0..20) |_| try text.appendSlice(std.testing.allocator, "eleven twelve thirteen fourteen ");
    dvui.clipboardTextSet(text.items);
    try r.run("text.edit.paste");
    try r.run("text.move.flow-start");
    for (0..9) |_| try r.run("text.select.word-next");
    try r.run("text.style.bold");
    try r.frames(3);
    try r.run("flow.open");
    try r.frames(6);
    const lines = api.flowEditorLines();
    try std.testing.expect(lines[1] > 4);
    try std.testing.expectEqual(lines[1], lines[0]);
    // The first line's end, then down: past the short one and back, at the
    // column it left.
    try r.run("text.move.flow-start");
    try r.frames(3);
    try r.run("text.move.line-end");
    try r.frames(3);
    const end = api.caretStop().?;
    try std.testing.expectEqual(0, end.line);
    try std.testing.expect(end.along > 200);
    try r.run("text.move.line-start");
    try r.frames(3);
    try std.testing.expectEqual(0, api.caretStop().?.along);
    for (0..40) |_| try r.run("text.move.char-next");
    try r.frames(3);
    const from = api.caretStop().?;
    const down = lines[1] - 1;
    for (0..down) |_| {
        try r.run("text.move.line-down");
        try r.frames(2);
    }
    try std.testing.expectEqual(from.line + down, api.caretStop().?.line);
    try std.testing.expectApproxEqAbs(from.along, api.caretStop().?.along, 12);
    for (0..down) |_| {
        try r.run("text.move.line-up");
        try r.frames(2);
    }
    try std.testing.expectEqual(from.line, api.caretStop().?.line);
    try std.testing.expectApproxEqAbs(from.along, api.caretStop().?.along, 12);
}

test "Layout: single column: one upright column, its text stacked a character at a time down it" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    const m = api.model();
    try r.run("tool.layout-single-column");
    try r.frames(1);
    try std.testing.expectEqualStrings("add_tracks", api.toolName());
    // Dragged out either way: it stands up, a column.
    try r.drag(api.screenOf(30, 80).?, api.screenOf(31, 20).?);
    try r.frames(2);
    try dvui.testing.writeText("ENTER");
    try r.frames(3);
    const regs = m.regionsIn(.{ .space = api.shownSpace() });
    try std.testing.expectEqual(@as(usize, 1), regs.len);
    try std.testing.expect(regs[0].kind == .track);
    try std.testing.expect(regs[0].major() == .column);
    // A character at a time, down the column, each upright.
    const boxes = api.placedLabelBoxes();
    try std.testing.expect(boxes.len >= 5);
    for (boxes[1..], boxes[0 .. boxes.len - 1]) |b, a| try std.testing.expect(b.y1 < a.y1);
    try saveAs(&r, scratch ++ "/single-column.gnf");
}

/// The pointer pressed at `a` and moved to `b`, still held.
fn grab(r: *Run, a: dvui.Point.Physical, b: dvui.Point.Physical) !void {
    const cw = dvui.currentWindow();
    _ = try cw.addEventMouseMotion(.{ .pt = a });
    try r.frames(1);
    _ = try cw.addEventMouseButton(.left, .press);
    try r.frames(1);
    for (1..5) |k| {
        const f: f32 = @as(f32, @floatFromInt(k)) / 4;
        _ = try cw.addEventMouseMotion(.{ .pt = .{ .x = a.x + (b.x - a.x) * f, .y = a.y + (b.y - a.y) * f } });
        try r.frames(1);
    }
}

fn letGo(r: *Run) !void {
    _ = try dvui.currentWindow().addEventMouseButton(.left, .release);
    try r.frames(2);
}

test "tabs: dragged by the tool kit to a half of a window and back, nothing moved before it is let go; escape and undo leave it" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try openExample(&r, "PC keyboard");
    api.closeOtherTabs();
    try r.frames(2);
    api.openSheetFromBrowser(0);
    try r.frames(2);
    const sheet = api.activeIndex();
    const steps = api.history().stepCount();
    const off = struct {
        fn f(v: u8) dvui.Point.Physical {
            const b = api.tabRect(v).?;
            return .{ .x = b.x + b.w * 0.6, .y = b.y + b.h / 2 };
        }
    }.f;
    const body = api.viewBody(sheet).?;
    const right: dvui.Point.Physical = .{ .x = body.x + body.w * 0.95, .y = body.y + body.h / 2 };
    // Held over the right edge: two windows only once let go.
    try grab(&r, off(sheet), right);
    try std.testing.expectEqual(1, api.windowCount());
    try r.key(.escape, .none);
    try letGo(&r);
    try std.testing.expectEqual(1, api.windowCount());
    try grab(&r, off(sheet), right);
    try r.run("edit.undo");
    try letGo(&r);
    try std.testing.expectEqual(1, api.windowCount());
    try std.testing.expectEqual(steps, api.history().stepCount());
    try r.drag(off(sheet), right);
    try std.testing.expectEqual(2, api.windowCount());
    try std.testing.expectEqual(sheet, api.activeIndex());
    try std.testing.expectEqual(.sheet, api.activeView().kind);
    try std.testing.expect(!api.isPreview(sheet));
    try std.testing.expect(!api.activeSplit().?.first);
    // Back among the canvas's tabs, before it: its own window goes.
    const canvas: u8 = for (0..16) |v| {
        if (v != sheet and api.tabRect(@intCast(v)) != null) break @intCast(v);
    } else unreachable;
    try r.drag(off(sheet), off(canvas));
    try std.testing.expectEqual(1, api.windowCount());
    try std.testing.expectEqual(2, api.activeTabs());
    try std.testing.expect(api.tabRect(sheet).?.x < api.tabRect(canvas).?.x);
    // A click shows a tab; a key the next one; a key moves it to a window.
    try r.frames(2);
    try r.clickAt(off(canvas));
    try std.testing.expectEqual(canvas, api.activeIndex());
    try r.run("views.tab-next");
    try r.frames(2);
    try std.testing.expectEqual(sheet, api.activeIndex());
    try r.run("views.move-tab");
    try r.frames(2);
    try std.testing.expectEqual(2, api.windowCount());
    try std.testing.expectEqual(sheet, api.activeIndex());
    try std.testing.expectEqual(steps, api.history().stepCount());
}

test "sheet drags: chosen, moved, filled and sized by the tool kit, each one step, none before it is let go" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    sheet_view.newWorksheet();
    try r.frames(3);
    const id = api.model().sheets.items[0].id;
    for ([_][]const u8{ "1", "3", "x" }, 0..) |t, i| try sheet_view.edit.setCellText(id, i, 0, t, null);
    try r.frames(2);
    const Cells = struct {
        id: layout.model.ObjectId,
        fn mid(c: @This(), row: usize, col: usize) dvui.Point.Physical {
            const b = api.cellRect(c.id, row, col).?;
            return .{ .x = b.x + b.w / 2, .y = b.y + b.h / 2 };
        }
        fn corner(c: @This(), row: usize, col: usize) dvui.Point.Physical {
            const b = api.cellRect(c.id, row, col).?;
            return .{ .x = b.x + b.w, .y = b.y + b.h };
        }
        fn text(c: @This(), row: usize, col: usize) []const u8 {
            const m = api.model();
            return m.sheets.items[m.sheetIndex(c.id).?].gridCell(row, col);
        }
    };
    const c: Cells = .{ .id = id };
    // Chosen by a drag; escape puts back what was chosen.
    try r.clickAt(c.mid(4, 3));
    try grab(&r, c.mid(0, 0), c.mid(1, 0));
    try std.testing.expectEqual([2]usize{ 1, 0 }, app_doc.sheet_sel.anchor.?);
    try r.key(.escape, .none);
    try std.testing.expectEqual(4, app_doc.sheet_sel.row);
    try letGo(&r);
    try std.testing.expectEqual(4, app_doc.sheet_sel.row);
    try r.drag(c.mid(0, 0), c.mid(1, 0));
    try std.testing.expectEqual(0, app_doc.sheet_sel.row);
    // Filled: nothing is written until it is let go; then a series.
    const steps = api.history().stepCount();
    try grab(&r, c.corner(1, 0), c.mid(4, 0));
    try std.testing.expectEqualStrings("x", c.text(2, 0));
    try letGo(&r);
    try std.testing.expectEqualStrings("5", c.text(2, 0));
    try std.testing.expectEqualStrings("9", c.text(4, 0));
    try std.testing.expectEqual(steps + 1, api.history().stepCount());
    // Undone, held: only what is held goes. Then the fill.
    try grab(&r, c.corner(4, 0), c.mid(8, 0));
    try r.run("edit.undo");
    try letGo(&r);
    try std.testing.expectEqualStrings("9", c.text(4, 0));
    try std.testing.expectEqualStrings("", c.text(6, 0));
    try r.run("edit.undo");
    try std.testing.expectEqualStrings("x", c.text(2, 0));
    // Moved by its edge.
    try r.drag(c.mid(0, 0), c.mid(1, 0));
    const edge = api.cellRect(id, 0, 0).?;
    try r.drag(.{ .x = edge.x + 1, .y = edge.y + edge.h / 2 }, c.mid(3, 2));
    try std.testing.expectEqualStrings("", c.text(0, 0));
    try std.testing.expectEqualStrings("1", c.text(3, 2));
    try std.testing.expectEqualStrings("3", c.text(4, 2));
    try std.testing.expectEqual(3, app_doc.sheet_sel.row);
    // A column sized: shown as it goes, the document's once let go.
    const b = api.cellRect(id, 0, 1).?;
    const at: dvui.Point.Physical = .{ .x = b.x + b.w - 1, .y = b.y - 5 };
    const before = api.history().stepCount();
    try grab(&r, at, .{ .x = at.x + 40, .y = at.y });
    try std.testing.expectApproxEqAbs(b.w + 40, api.cellRect(id, 0, 1).?.w, 1.5);
    try std.testing.expectEqual(before, api.history().stepCount());
    try r.key(.escape, .none);
    try std.testing.expectApproxEqAbs(b.w, api.cellRect(id, 0, 1).?.w, 0.5);
    try letGo(&r);
    try r.drag(at, .{ .x = at.x + 40, .y = at.y });
    try std.testing.expectApproxEqAbs(b.w + 40, api.cellRect(id, 0, 1).?.w, 1.5);
    try std.testing.expectEqual(before + 1, api.history().stepCount());
    // Pointed at while a formula is typed.
    try r.clickAt(c.mid(8, 0));
    try dvui.testing.writeText("=SUM(");
    try r.frames(2);
    try r.drag(c.mid(3, 2), c.mid(4, 2));
    try std.testing.expectEqualStrings("=SUM(C4:C5", sheet_view.entry.now().?.text());
}

test "panel editing: a tile placed by a click, across points by a drag, shown as it goes" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try openExample(&r, "HP-15C");
    api.closeOtherTabs();
    try r.frames(3);
    const plate = api.panelNamed("HP-15C keys").?;
    try r.select("\"HP-15C keys\"");
    try r.press("panel.edit");
    try r.frames(3);
    const tiles = struct {
        fn f(p: usize) usize {
            return api.model().panels.items[p].content.grids.items[0].instances.items.len;
        }
    }.f;
    const n = tiles(plate);
    const steps = api.history().stepCount();
    const p0 = api.gridPoint(plate, 0, 0, 0).?;
    // On one that is there: chosen, nothing made.
    try r.clickAt(p0);
    try std.testing.expect(app_doc.state.context == .tile);
    try std.testing.expectEqual(steps, api.history().stepCount());
    // Removed, then placed again.
    try r.key(.delete, .none);
    try std.testing.expectEqual(n - 1, tiles(plate));
    try r.clickAt(p0);
    try std.testing.expectEqual(n, tiles(plate));
    try std.testing.expectEqual(steps + 2, api.history().stepCount());
    // Across two points: one tile in place of two, seen before it is let
    // go; escape leaves them.
    const p1 = api.gridPoint(plate, 0, 1, 0).?;
    try grab(&r, p0, p1);
    try std.testing.expectEqual(n - 1, tiles(plate));
    try std.testing.expectEqual(steps + 2, api.history().stepCount());
    try r.key(.escape, .none);
    try std.testing.expectEqual(n, tiles(plate));
    try letGo(&r);
    try std.testing.expectEqual(n, tiles(plate));
    try r.drag(p0, p1);
    try std.testing.expectEqual(n - 1, tiles(plate));
    try std.testing.expectEqual(steps + 3, api.history().stepCount());
    try r.run("edit.undo");
    try std.testing.expectEqual(n, tiles(plate));
    try r.press("panel.editing.leave-panel-editing");
    try std.testing.expect(!api.panelEditing());
}

test "My 3D printing filaments: the filaments extension's list as an editable sheet, opened" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try std.testing.expect(sheet_view.importFromExtension("filaments", "sheets/fdm-filaments.csv", "My filaments") != null);
    try r.frames(3);
    const m = api.model();
    const mine = for (m.sheets.items) |sh| {
        if (std.mem.eql(u8, sh.name, "My filaments")) break sh;
    } else return error.NoSheet;
    try std.testing.expect(mine.gridRows() > 10);
    try std.testing.expect(!mine.readOnly());
    try std.testing.expect(m.sheetMatchesCsv(mine, wasm_widgets.extensionFile("filaments", "sheets/fdm-filaments.csv").?));
}

test "extensions: what each one makes is kept through saving and reopening" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    // Sheets from the fasteners and filaments extensions' resources.
    try std.testing.expect(sheet_view.importFromExtension("fasteners", "sheets/iso-metric-coarse.csv", "Bolts") != null);
    try std.testing.expect(sheet_view.importFromExtension("filaments", "sheets/fdm-filaments.csv", "Filaments") != null);
    try r.frames(3);
    // Gridfinity's geometry, a generated object on the canvas; the colour
    // mixer's widgets in a tab of their own.
    const grid = wasm_widgets.indexOf("gridfinity") orelse return error.NoExtension;
    gui.showExtension(grid);
    try r.frames(3);
    const mixer = wasm_widgets.indexOf("colour-mixer") orelse return error.NoExtension;
    gui.showExtension(mixer);
    try r.frames(3);
    try std.testing.expect(gui.extensionOpen());
    const m = api.model();
    const ci = m.canvasIndex().?;
    try std.testing.expectEqual(1, m.spaces.items[ci].generated.items.len);
    const args = try std.testing.allocator.dupe(u8, m.spaces.items[ci].generated.items[0].args);
    defer std.testing.allocator.free(args);
    try saveAs(&r, scratch ++ "/extensions.gnf");
    // Read back as a file: the sheets match their sources, the generated
    // object keeps its extension, operation and arguments.
    const a = std.heap.c_allocator;
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, scratch ++ "/extensions.gnf", a, .unlimited);
    defer a.free(bytes);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    var back = try layout.history.openFile(a, bytes);
    defer {
        back.model.deinit();
        back.history.deinit();
    }
    const bm = &back.model;
    var found: usize = 0;
    for (bm.sheets.items) |sh| {
        if (std.mem.eql(u8, sh.name, "Bolts")) {
            try std.testing.expect(bm.sheetMatchesCsv(sh, wasm_widgets.extensionFile("fasteners", "sheets/iso-metric-coarse.csv").?));
            found += 1;
        }
        if (std.mem.eql(u8, sh.name, "Filaments")) {
            try std.testing.expect(bm.sheetMatchesCsv(sh, wasm_widgets.extensionFile("filaments", "sheets/fdm-filaments.csv").?));
            found += 1;
        }
    }
    try std.testing.expectEqual(2, found);
    const bci = bm.canvasIndex().?;
    try std.testing.expectEqual(1, bm.spaces.items[bci].generated.items.len);
    const g = bm.spaces.items[bci].generated.items[0];
    try std.testing.expectEqualStrings("gridfinity", g.extension);
    try std.testing.expectEqualStrings(args, g.args);
}

test "saving: saved in the background, over and over, changed elsewhere, left while saving" {
    var r = try Run.start(@src());
    defer r.stop();
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    const dir = scratch ++ "/saving";
    cwd.deleteTree(io, dir) catch {};
    const path = dir ++ "/part.gnf";
    const Part = struct {
        fn edit(name: []const u8) !void {
            _ = try api.history().do(@constCast(api.model()), .addWorksheet, .{ name, @as(usize, 2), @as(usize, 2) });
        }
        /// How many sheets the file at `at` holds.
        fn sheets(at: []const u8) !usize {
            const gpa = std.testing.allocator;
            const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, at, gpa, .limited(1 << 26));
            defer gpa.free(bytes);
            var o = try layout.history.openFile(gpa, bytes);
            defer o.model.deinit();
            defer o.history.deinit();
            return o.model.sheets.items.len;
        }
    };
    try openExample(&r, "PC keyboard");
    const had = api.model().sheets.items.len;
    try saveAs(&r, path);
    try std.testing.expect(!api.history().isDirty());
    // Changed and saved again, twice.
    for (0..2) |k| {
        try Part.edit(if (k == 0) "One" else "Two");
        try std.testing.expect(api.history().isDirty());
        try r.run("file.save");
        try std.testing.expect(!api.promptOpen());
        try std.testing.expect(!api.history().isDirty());
        try std.testing.expectEqual(had + k + 1, try Part.sheets(path));
    }
    // Changed while it is saved, and saved again before that is done.
    try Part.edit("Three");
    try std.testing.expect(api.run("file.save", 0));
    try Part.edit("Four");
    try std.testing.expect(api.history().isDirty());
    try r.run("file.save");
    try std.testing.expect(!api.promptOpen());
    try std.testing.expect(!api.history().isDirty());
    try std.testing.expectEqual(had + 4, try Part.sheets(path));

    // Changed elsewhere: asked, then written over, theirs kept.
    var theirs_buf: [16]u8 = undefined;
    const other = scratch ++ "/saving-other.gnf";
    try cwd.copyFile(path, cwd, other, io, .{});
    try cwd.writeFile(io, .{ .sub_path = path, .data = "theirs" });
    try Part.edit("Five");
    try r.run("file.save");
    try std.testing.expect(api.promptOpen());
    try std.testing.expect(api.history().isDirty());
    // Enter chooses nothing here; Esc is Not now.
    try r.key(.enter, .none);
    try std.testing.expect(api.promptOpen());
    try r.key(.escape, .none);
    try std.testing.expect(!api.promptOpen());
    try std.testing.expect(api.history().isDirty());
    try std.testing.expectEqualStrings("theirs", try cwd.readFile(io, path, &theirs_buf));
    try r.run("file.save");
    try r.press("dialog.contention.overwrite-with-mine");
    try std.testing.expect(!api.promptOpen());
    try std.testing.expectEqual(had + 5, try Part.sheets(path));
    try std.testing.expect(std.mem.startsWith(u8, api.statusText(), "Written over it. Theirs is kept as part (backup"));
    // Again, and theirs opened, mine kept beside it.
    try cwd.copyFile(other, cwd, path, io, .{});
    try Part.edit("Six");
    try r.run("file.save");
    try r.press("dialog.contention.load-theirs");
    try std.testing.expect(!api.promptOpen());
    try std.testing.expectEqual(had + 4, api.model().sheets.items.len);
    // (In the log: that its fonts are not installed may be said after it.)
    try std.testing.expect(for (api.logEntries()) |e| {
        if (std.mem.startsWith(u8, e.text, "Opened theirs. Your version is saved as part (mine")) break true;
    } else false);

    // Closed while it is being saved: closed once it is written.
    try Part.edit("Seven");
    try std.testing.expect(api.run("file.save", 0));
    try std.testing.expect(api.run("file.close-part", 0));
    try r.frames(3);
    try std.testing.expect(!api.promptOpen());
    try std.testing.expect(!api.partOpen());
    try std.testing.expectEqual(had + 5, try Part.sheets(path));
}

test "prompts: Enter gives the answer that stands out, Esc puts one away and changes nothing" {
    var r = try Run.start(@src());
    defer r.stop();
    const dir = scratch ++ "/prompt-keys";
    std.Io.Dir.cwd().deleteTree(std.testing.io, dir) catch {};
    try openExample(&r, "PC keyboard");
    try saveAs(&r, dir ++ "/part.gnf");
    // Unsaved changes: Esc stays, Enter saves and goes on.
    _ = try api.history().do(@constCast(api.model()), .addWorksheet, .{ "One", @as(usize, 2), @as(usize, 2) });
    try r.run("file.close-part");
    try std.testing.expect(api.promptOpen());
    try r.key(.escape, .none);
    try std.testing.expect(!api.promptOpen());
    try std.testing.expect(api.partOpen() and api.history().isDirty());
    // Not now, a read-only file's notice: both keys are OK.
    for ([_]dvui.enums.Key{ .enter, .escape }) |k| {
        api.sayReadOnly("part.gnf");
        try r.frames(2);
        try std.testing.expect(api.promptOpen());
        try r.key(k, .none);
        try std.testing.expect(!api.promptOpen());
    }
    // A save that did not finish: Esc leaves it for the next opening.
    api.askPendingSave(dir ++ "/other.gnf");
    try r.frames(2);
    try r.key(.escape, .none);
    try std.testing.expect(!api.askPendingSaveOpen());
    // A new flow: Esc makes none, Enter one.
    const flows = api.model().flows.items.len;
    try r.run("flows.new");
    try r.key(.escape, .none);
    try std.testing.expectEqual(flows, api.model().flows.items.len);
    try r.run("flows.new");
    try r.key(.enter, .none);
    try std.testing.expectEqual(flows + 1, api.model().flows.items.len);
    // Over that flow, being typed in: Enter is the prompt's, not its text's.
    try r.run("file.close-part");
    try std.testing.expect(api.promptOpen());
    try r.key(.enter, .none);
    // (Closed once it is written, on a lane.)
    for (0..2000) |_| {
        if (!api.partOpen()) break;
        try std.testing.io.sleep(.fromMilliseconds(1), .awake);
        try r.frames(1);
    }
    try std.testing.expect(!api.promptOpen());
    try std.testing.expect(!api.partOpen());
}

test "saving: a save that begins part way through a drag writes the document without it, and the drag goes on" {
    var r = try Run.start(@src());
    defer r.stop();
    const gpa = std.testing.allocator;
    const dir = scratch ++ "/saving-drag";
    std.Io.Dir.cwd().deleteTree(std.testing.io, dir) catch {};
    const path = dir ++ "/part.gnf";
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try saveAs(&r, path);
    try r.clickAt(api.screenOf(150, 100).?);
    try r.key(.r, .none);
    const a = api.screenOf(40, 120).?;
    const b = api.screenOf(160, 60).?;
    const cw = dvui.currentWindow();
    _ = try cw.addEventMouseMotion(.{ .pt = a });
    try r.frames(1);
    _ = try cw.addEventMouseButton(.left, .press);
    try r.frames(1);
    for (1..5) |k| {
        const f: f32 = @as(f32, @floatFromInt(k)) / 4;
        _ = try cw.addEventMouseMotion(.{ .pt = .{ .x = a.x + (b.x - a.x) * f, .y = a.y + (b.y - a.y) * f } });
        try r.frames(1);
    }
    try std.testing.expect(api.trying());
    try std.testing.expect(api.model().spaces.items[0].regions.items.len > 0);
    try std.testing.expect(api.saveNow(path));
    try r.frames(2);
    {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, gpa, .limited(1 << 26));
        defer gpa.free(bytes);
        var o = try layout.history.openFile(gpa, bytes);
        defer o.model.deinit();
        defer o.history.deinit();
        try std.testing.expectEqual(0, o.model.spaces.items[0].regions.items.len);
    }
    try std.testing.expect(api.trying());
    _ = try cw.addEventMouseButton(.left, .release);
    try r.frames(3);
    try std.testing.expect(!api.trying());
    try std.testing.expect(api.model().spaces.items[0].regions.items.len > 0);
    try std.testing.expect(api.history().isDirty());
}

test "following: a canvas and a 3D view show what a sketch's panel becomes as it is drawn, however closely they follow; escape, undo and what is saved have none of it" {
    var r = try Run.start(@src());
    defer r.stop();
    const gpa = std.testing.allocator;
    const dir = scratch ++ "/following";
    std.Io.Dir.cwd().deleteTree(std.testing.io, dir) catch {};
    const path = dir ++ "/part.gnf";
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try saveAs(&r, path);
    api.closeOtherTabs();
    // A panel made from a sketch's triangle, which nothing holds.
    const sk = try api.act(.newSketch, .{});
    const corners = [3]layout.geom.Point{ .{ .x = -20, .y = -15 }, .{ .x = 20, .y = 0 }, .{ .x = -20, .y = 15 } };
    var side: [3]u32 = undefined;
    for (&side, 0..) |*g, i| g.* = try api.act(.editSketch, .{ sk, .{ .segment = .{ .a = corners[i], .b = corners[(i + 1) % 3] } } });
    for (side, 0..) |g, i| _ = try api.act(.editSketch, .{ sk, .{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = g, .role = .end }, .{ .geom = side[(i + 1) % 3], .role = .start } } } } } });
    _ = try api.act(.insertSketchPanel, .{ 0, sk, .{ .x = 0, .y = 0 } });
    try r.frames(2);
    // The canvas, in 3D beside it, and the sketch.
    try r.run("view.depth-beside");
    try r.frames(3);
    try r.press("views.split-across");
    try r.frames(2);
    api.openSketch(sk);
    try r.frames(3);
    try std.testing.expectEqual(3, api.windowCount());
    const W = struct {
        fn of(m: ?*const layout.Model) f64 {
            return (m orelse return 0).panels.items[0].wMm();
        }
    };
    const real = W.of(api.model());
    try std.testing.expectApproxEqAbs(40, real, 0.01);
    defer api.follow("Live");
    const cw = dvui.currentWindow();
    const at = struct {
        fn f(x: f64) dvui.Point.Physical {
            return api.toScreen(.{ .x = x, .y = 0 }).?;
        }
    }.f;
    for ([_]?[]const u8{ "Live", "At most every so often", "On commit", "Coalescing", null }) |how| {
        api.follow(how);
        const live = if (how) |h| std.mem.eql(u8, h, "Live") else false;
        _ = try cw.addEventMouseMotion(.{ .pt = at(20) });
        try r.frames(1);
        _ = try cw.addEventMouseButton(.left, .press);
        try r.frames(1);
        for ([_]f64{ 21, 23, 24, 25 }) |x| {
            _ = try cw.addEventMouseMotion(.{ .pt = at(x) });
            try r.frames(1);
        }
        try r.frames(6);
        // The document has nothing of it, nor has a file saved now.
        try std.testing.expectApproxEqAbs(real, W.of(api.model()), 1e-9);
        if (live) {
            try std.testing.expect(W.of(api.followed()) > real + 3);
            try std.testing.expect(api.saveNow(path));
            try r.frames(3);
            const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, gpa, .limited(1 << 26));
            defer gpa.free(bytes);
            var o = try layout.history.openFile(gpa, bytes);
            defer o.model.deinit();
            defer o.history.deinit();
            try std.testing.expectApproxEqAbs(real, W.of(&o.model), 1e-6);
        }
        if (how == null or std.mem.eql(u8, how.?, "On commit")) try std.testing.expect(api.followed() == null);
        // Escaped: as it was.
        try r.key(.escape, .none);
        _ = try cw.addEventMouseButton(.left, .release);
        try r.frames(4);
        try std.testing.expect(api.followed() == null);
        // Done, and not accepted yet: followed, but for the last.
        try r.drag(at(20), at(25));
        var n: usize = 0;
        while (how != null and api.followed() == null and n < 600) : (n += 1) try r.frames(1);
        try std.testing.expectApproxEqAbs(real, W.of(api.model()), 1e-9);
        if (how != null) {
            try r.frames(6);
            try std.testing.expect(W.of(api.followed()) > real + 3);
        } else try std.testing.expect(api.followed() == null);
        try r.run("edit.undo");
        try r.frames(4);
        try std.testing.expect(api.followed() == null);
        try std.testing.expectApproxEqAbs(real, W.of(api.model()), 1e-9);
    }
    // Updated: the document has it, and the copy goes.
    api.follow("Live");
    try r.drag(at(20), at(25));
    try r.frames(6);
    try r.run("sketch.end.update");
    try r.frames(4);
    try std.testing.expect(api.followed() == null);
    try std.testing.expect(W.of(api.model()) > real + 3);
    const c = api.followCounts();
    try std.testing.expect(c.updates > 0 and c.receiving.n > 0 and c.errors == 0);
}

test "a file kept with a sketch's tab in front opens on that sketch" {
    var r = try Run.start(@src());
    defer r.stop();
    api.openNamed("arcs");
    try r.frames(3);
    try std.testing.expect(api.model().isHome(api.shownSpace()));
    try std.testing.expectEqual(2, api.activeTabs());
    // Fitted to the sketch as it is drawn, though it was never accepted.
    try std.testing.expect(api.viewNow().ppm < 1000);
}

test "files: what is being tried is let go before a file is asked for" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(3);
    const cw = dvui.currentWindow();
    for ([_][]const u8{ "file.export-svg", "file.import-text" }) |action| {
        // (The keyboard is the canvas's again after a prompt.)
        if (std.mem.eql(u8, api.toolName(), "select")) try r.clickAt(api.screenOf(150, 100).?);
        if (std.mem.eql(u8, api.toolName(), "select")) try r.key(.r, .none);
        // Part way through a rectangle's drag.
        _ = try cw.addEventMouseMotion(.{ .pt = api.screenOf(40, 120).? });
        try r.frames(1);
        _ = try cw.addEventMouseButton(.left, .press);
        try r.frames(1);
        for ([_]f64{ 70, 100, 130, 160 }) |x| {
            _ = try cw.addEventMouseMotion(.{ .pt = api.screenOf(x, 140 - x / 2).? });
            try r.frames(1);
        }
        if (!api.trying()) {
            std.debug.print("{s}: nothing tried with {s}\n", .{ action, api.toolName() });
            return error.NothingTried;
        }
        try std.testing.expect(api.model().spaces.items[0].regions.items.len > 0);
        try r.run(action);
        try std.testing.expect(!api.trying());
        try std.testing.expectEqual(0, api.model().spaces.items[0].regions.items.len);
        _ = try cw.addEventMouseButton(.left, .release);
        try r.frames(2);
        try std.testing.expectEqual(0, api.model().spaces.items[0].regions.items.len);
        // The prompt closed.
        try r.press("dialog.file.cancel");
        try r.frames(2);
    }
}

test "a face: filled, and holding content or not, from Properties" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(3);
    const pi = try api.act(.addShape, .{ 0, .none, .round_rect, .{ .x0 = 0, .y0 = 0, .x1 = 60, .y1 = 40 }, 0 });
    _ = try api.act(.addFillStyle, .{ "Copper", layout.model.FillStyle{ .color = .hex("#d98a4e"), .pattern = .solid } });
    try r.frames(2);
    try r.select(api.model().nameOf(api.model().panels.items[pi]));
    try r.choose("panel.fill", "Copper");
    try r.frames(2);
    const p = api.model().panels.items[pi];
    try std.testing.expect(p.fill.obj() != null and p.content.art.items.len == 1);
    try std.testing.expect(p.content.holds);
    try r.press("panel.holds");
    try r.frames(2);
    try std.testing.expect(!api.model().panels.items[pi].content.holds);
}

test "an outline drawn by hand: a track's, opened, flagged and made again; what leaves a panel flagged" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(3);
    const m = api.model();
    const here: layout.model.Parent = .{ .space = 0 };
    const style = try api.act(.addStyle, .{ "Body", .{ .cap_height = 3 } });
    const ri = try api.act(.addTracks, .{ here, .{ .name = "Words", .origin = .{ .x = 0, .y = 40 }, .style = style, .count = 5, .length = 10, .pitch = 5 } });
    try r.frames(2);
    try r.select("Canvas.Words");
    try r.press("track.draw-outline");
    try r.frames(3);
    const id = m.regionsIn(here)[ri].id;
    const si = m.outlineSketch(id).?;
    const on = m.regionsIn(here)[ri].outline.?.on;
    _ = try api.act(.editSketch, .{ si, layout.model.SketchEdit{ .remove = m.sketches.items[si].sketch.named_faces.items[on.face.?].pieces.items[0].geom } });
    try r.frames(3);
    try std.testing.expect(try m.outlineLost(id));
    try r.select("Canvas.Words");
    try r.press("track.remake-outline");
    try r.frames(2);
    try std.testing.expect(m.regionsIn(here)[ri].outline == null);
}

test "turned: a panel and a group by Properties and by the Transform tool, picked and dragged where they are shown" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(3);
    const m = api.model();
    const at = struct {
        fn f(x: f64, y: f64) dvui.Point.Physical {
            return api.toScreen(.{ .x = x, .y = y }).?;
        }
    }.f;
    const near = struct {
        fn f(want: f64, got: f64) !void {
            try std.testing.expectApproxEqAbs(want, got, 0.05);
        }
    }.f;
    // A bar 60 × 10 about (30, 5), a quarter turn: upright there.
    const pi = try api.act(.addShape, .{ 0, .none, .rect, .{ .x0 = 0, .y0 = 0, .x1 = 60, .y1 = 10 }, 0 });
    const id = m.panels.items[pi].id;
    try r.frames(3);
    try r.select(m.nameOf(m.panels.items[pi]));
    try r.press("transform.show");
    try r.frames(2);
    try r.field("transform.rotate", "90");
    try r.frames(3);
    var b = m.shownBox(id).?;
    try near(25, b.x0);
    try near(35, b.y1);
    try std.testing.expectEqual(90, layout.model.measure.degOf(m.panels.items[pi].own.rotate));
    // Picked where it is shown, not where it was made.
    try r.clickAt(at(5, 5));
    try std.testing.expect(api.context() != .panel);
    try r.clickAt(at(30, 30));
    try std.testing.expect(api.context() == .panel);
    // The Transform tool: a quarter turn back about its middle, in steps
    // of the pointer's own.
    try r.run("tool.transform");
    try r.drag(at(30, 25), at(50, 5));
    try r.frames(4);
    try near(0, layout.model.measure.degOf(m.panels.items[pi].own.rotate));
    try r.run("tool.transform");
    // Two in a group, turned as one: neither is changed.
    const q = try api.act(.addShape, .{ 0, .none, .rect, .{ .x0 = 0, .y0 = 20, .x1 = 60, .y1 = 30 }, 0 });
    const g = try api.act(.makeGroup, .{ @as([]const layout.model.ObjectId, &.{ id, m.panels.items[q].id }), @as([]const u8, "Pair") });
    try r.frames(3);
    try r.clickAt(at(30, 25));
    try std.testing.expectEqual(g, api.context().group);
    try r.press("transform.show");
    try r.frames(2);
    try r.field("transform.rotate", "90");
    try r.frames(3);
    b = m.shownBox(id).?;
    try near(35, b.x0);
    try near(45, b.x1);
    try near(45, b.y1);
    // Moved as it is seen.
    try r.drag(at(40, 20), at(50, 20));
    try r.frames(4);
    b = m.shownBox(id).?;
    try near(45, b.x0);
    try near(45, b.y1);
    // Dissolved: nothing moves.
    try r.press("group.ungroup");
    try r.frames(3);
    const c = m.shownBox(id).?;
    try near(b.x0, c.x0);
    try near(b.y1, c.y1);
}

test "files: a part exported self-contained, and its chosen panel as 3MF with its edges rounded" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(3);
    const pi = try api.act(.addShape, .{ 0, .none, .round_rect, .{ .x0 = 0, .y0 = 0, .x1 = 60, .y1 = 40 }, 0 });
    try api.act(.setPanelPromoted, .{ pi, true });
    var f = api.model().panels.items[pi].part.fab;
    f.layers = &.{.{ .name = "Base", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = layout.model.measure.mm(3), .op = .{ .add = .{ .name = "black", .color = .hex("#202020") } } }};
    f.edges = &.{.{ .name = "Round", .face = .{ .layer = 0, .top = true }, .size = 1 }};
    try api.act(.setPanelFab, .{ pi, f });
    try r.frames(2);
    const a = std.testing.allocator;
    const io = dvui.io;
    const dir = "/tmp/graven-gui-test-files";
    std.Io.Dir.cwd().deleteTree(io, dir) catch {};
    defer std.Io.Dir.cwd().deleteTree(io, dir) catch {};
    for ([_][2][]const u8{ .{ "file.export-part", dir ++ "/part.gnf" }, .{ "file.export-3mf", dir ++ "/panel.3mf" } }) |x| {
        try r.select(api.model().nameOf(api.model().panels.items[pi]));
        try r.run(x[0]);
        try r.frames(2);
        try dvui.testing.pressKey(.a, .lcontrol);
        try r.frames(1);
        try dvui.testing.writeText(x[1]);
        try r.frames(1);
        try r.press("dialog.file.export");
        try r.plansWritten();
    }
    const part = try std.Io.Dir.cwd().readFileAlloc(io, dir ++ "/part.gnf", a, .limited(1 << 24));
    defer a.free(part);
    var opened = try layout.history.openFile(a, part);
    defer {
        opened.model.deinit();
        opened.history.deinit();
    }
    try std.testing.expectEqual(1, opened.model.panels.items.len);
    const solid = try std.Io.Dir.cwd().readFileAlloc(io, dir ++ "/panel.3mf", a, .limited(1 << 24));
    defer a.free(solid);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    // (A square plate has a few hundred at most: this one's arcs are rounded.)
    try std.testing.expect((try layout.threemf.read.read3mf(arena.allocator(), solid)).tris.len > 40);
}

/// Menu action `action`, and `path` named in the file prompt it opens.
fn nameFile(r: *Run, action: []const u8, button: []const u8, path: []const u8) !void {
    try r.run(action);
    try r.frames(2);
    try dvui.testing.pressKey(.a, .lcontrol);
    try r.frames(1);
    try dvui.testing.writeText(path);
    try r.frames(1);
    var b: [64]u8 = undefined;
    try r.press(try std.fmt.bufPrint(&b, "dialog.file.{s}", .{button}));
    try r.frames(3);
}

test "files: imported, exported and opened off the event thread, what is wrong with one said" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(3);
    const a = std.testing.allocator;
    const io = dvui.io;
    const cwd = std.Io.Dir.cwd();
    const dir = "/tmp/graven-gui-test-files2";
    cwd.deleteTree(io, dir) catch {};
    defer cwd.deleteTree(io, dir) catch {};
    try cwd.createDirPath(io, dir);
    for ([_][2][]const u8{
        .{ "prices.csv", "name,price\nbolt,2\nnut,1\n" },
        .{ "words.txt", "One line.\nAnother.\n" },
        .{ "bad.csv", "a\x00b" },
        .{ "bad.gnf", "nothing of the kind" },
        .{ "square.gcode", "G21\nG90\nM82\nG92 E0\nG1 X0 Y0 Z0.2 F1200\nG1 X20 Y0 E1\nG1 X20 Y20 E2\nG1 X0 Y20 E3\nG1 X0 Y0 E4\n" },
    }) |f| {
        const path = try std.fs.path.join(a, &.{ dir, f[0] });
        defer a.free(path);
        try cwd.writeFile(io, .{ .sub_path = path, .data = f[1] });
    }
    // In, each one undoable step.
    try nameFile(&r, "file.import-figure", "import", "examples/figures/caps-and-joins.svg");
    try std.testing.expectEqual(1, api.model().figures.items.len);
    try nameFile(&r, "file.place-image", "place", "examples/terrain/Hills.png");
    try std.testing.expectEqual(1, api.model().spaces.items[0].images.items.len);
    try nameFile(&r, "file.import-text", "import", dir ++ "/words.txt");
    try std.testing.expectEqual(1, api.model().flows.items.len);
    try std.testing.expectEqual(1, api.model().flows.items[0].sources.items.len);
    try nameFile(&r, "file.import-legend-sheet", "import", dir ++ "/prices.csv");
    try std.testing.expectEqual(1, api.model().sheets.items.len);
    try std.testing.expectEqualStrings("bolt", api.model().sheets.items[0].gridCell(1, 0));
    try nameFile(&r, "file.import-program", "import", dir ++ "/square.gcode");
    try std.testing.expectEqual(1, api.model().machine_programs.items.len);
    // Out: the sheet as CSV and as a workbook, the figure as SVG.
    try r.select("prices");
    try nameFile(&r, "file.export-legend-sheet", "export", dir ++ "/out/sheet.csv");
    try nameFile(&r, "file.export-legend-sheet", "export", dir ++ "/book.xlsx");
    const csv = try cwd.readFileAlloc(io, dir ++ "/out/sheet.csv", a, .limited(1 << 20));
    defer a.free(csv);
    try std.testing.expect(std.mem.indexOf(u8, csv, "bolt,2") != null);
    try r.select(api.model().nameOf(api.model().figures.items[0]));
    try nameFile(&r, "file.export-drawing-svg", "export", dir ++ "/figure.svg");
    const svg = try cwd.readFileAlloc(io, dir ++ "/figure.svg", a, .limited(1 << 20));
    defer a.free(svg);
    try std.testing.expect(std.mem.indexOf(u8, svg, "</svg>") != null);
    // The workbook back in: its sheet's name is taken, so it gets another.
    try nameFile(&r, "file.import-legend-sheet", "import", dir ++ "/book.xlsx");
    try std.testing.expectEqual(2, api.model().sheets.items.len);
    try std.testing.expect(!std.mem.eql(u8, api.model().sheets.items[0].name, api.model().sheets.items[1].name));
    // What cannot be read changes nothing, and why is said.
    const rev = api.model().revision;
    try nameFile(&r, "file.import-figure", "import", dir ++ "/none.svg");
    try std.testing.expectEqualStrings("That file could not be read. ", api.statusText());
    try nameFile(&r, "file.import-figure", "import", dir ++ "/words.txt");
    try std.testing.expectEqualStrings("That file is not an SVG drawing. ", api.statusText());
    try std.testing.expectEqual(rev, api.model().revision);
    // (A part written whole, then opened in place of this one.)
    try nameFile(&r, "file.export-part", "export", dir ++ "/part.gnf");
    try nameFile(&r, "file.save-as", "save", dir ++ "/mine.gnf");
    try r.frames(3);
    try std.testing.expect(!api.history().isDirty());
    try nameFile(&r, "file.open", "open", dir ++ "/part.gnf");
    try r.frames(3);
    try std.testing.expectEqualStrings("Opened. ", api.statusText());
    try std.testing.expectEqual(1, api.model().figures.items.len);
    try std.testing.expectEqual(2, api.model().sheets.items.len);
}

test "the Hole tool: each click on a panel a hole, those made in one go alike; one undo a hole" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    const m = api.model();
    const pi = try api.act(.addShape, .{ 0, .none, .round_rect, .{ .x0 = 0, .y0 = 0, .x1 = 60, .y1 = 40 }, 0 });
    try api.act(.setPanelPromoted, .{ pi, true });
    try r.frames(2);
    try r.run("tool.hole");
    for ([_][2]f64{ .{ 20, 10 }, .{ 40, 30 } }) |at| {
        try r.clickAt(api.screenOf(at[0], at[1]).?);
        try r.frames(2);
    }
    const layers = m.panels.items[pi].part.fab.layers;
    const last = layers[layers.len - 1];
    try std.testing.expect(last.source == .holes and last.op == .subtract and last.depth == null);
    const sketch = m.sketches.items[m.sketches.items.len - 1].id;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const places = try m.holePlaces(arena.allocator(), sketch);
    try std.testing.expectEqual(@as(usize, 2), places.len);
    try std.testing.expectApproxEqAbs(@as(f64, 40), places[1].x, 0.6);
    try std.testing.expectApproxEqAbs(@as(f64, 30), places[1].y, 0.6);
    try r.run("edit.undo");
    try r.frames(2);
    try std.testing.expectEqual(@as(usize, 1), (try m.holePlaces(arena.allocator(), sketch)).len);
}

test "a tool an extension makes: the same holes as Graven's own Hole tool, its preview, undo and Escape the kit's" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    const m = api.model();
    var made: [2][]const u8 = undefined;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for (&made, 0..) |*text, k| {
        const y: f64 = 60 * @as(f64, @floatFromInt(k));
        const pi = try api.act(.addShape, .{ 0, .none, .round_rect, .{ .x0 = 0, .y0 = y, .x1 = 60, .y1 = y + 40 }, 0 });
        try api.act(.setPanelPromoted, .{ pi, true });
        try r.frames(2);
        if (k == 0) try r.run("tool.hole") else {
            const i = wasm_widgets.indexOf("hole-tool") orelse return error.NoExtension;
            try std.testing.expect(wasm_widgets.ready(i));
            gui.showExtension(i);
            try r.frames(1);
            try std.testing.expectEqualStrings("extension", api.toolName());
        }
        for ([_][2]f64{ .{ 20, y + 10 }, .{ 40, y + 30 } }) |at| {
            try r.clickAt(api.screenOf(at[0], at[1]).?);
            try r.frames(2);
        }
        const layers = m.panels.items[pi].part.fab.layers;
        const last = layers[layers.len - 1];
        try std.testing.expect(last.source == .holes);
        const si = m.sketchIndex(m.sketches.items[m.sketches.items.len - 1].id).?;
        const places = try m.holePlaces(a, m.sketches.items[si].id);
        try std.testing.expectEqual(2, places.len);
        // Where they are, what the layer is, and what the sketch holds.
        text.* = try std.fmt.allocPrint(a, "{d} {any} {t} {any} {any} {d:.3}", .{ layers.len, last.on, last.op, last.depth, last.source.holes.diameter, m.sketches.items[si].usedConst().geometry.items.len });
        for (places, [_][2]f64{ .{ 20, 10 }, .{ 40, 30 } }) |p, want| {
            try std.testing.expectApproxEqAbs(want[0], p.x, 0.6);
            try std.testing.expectApproxEqAbs(want[1], p.y, 0.6);
        }
        if (k == 1) {
            // Off a panel: refused in the tool's own words.
            try r.clickAt(api.screenOf(90, y + 20).?);
            try r.frames(2);
            try std.testing.expectEqualStrings("Holes: click on a panel (a shape is made one with P). ", api.statusText());
            try r.run("edit.undo");
            try r.frames(2);
            try std.testing.expectEqual(1, (try m.holePlaces(a, m.sketches.items[si].id)).len);
        }
        try r.key(.escape, .none);
        try r.frames(1);
        try std.testing.expectEqualStrings("select", api.toolName());
    }
    try std.testing.expectEqualStrings(made[0], made[1]);
}

test "a tool of an extension that knows what a circle is for: the screw suggested, taken, and the hole linked to the sheet" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    const m = api.model();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const pi = try api.act(.addShape, .{ 0, .none, .round_rect, .{ .x0 = 0, .y0 = 0, .x1 = 60, .y1 = 40 }, 0 });
    try api.act(.setPanelPromoted, .{ pi, true });
    // Circles drawn on it, for an M4 screw and for a 1/4 inch one.
    const si = try api.act(.newSketch, .{});
    try api.act(.setSketchSupport, .{ si, .{ .panel = m.refFor(layout.model.Face, m.panels.items[pi].id) } });
    _ = try api.act(.editSketch, .{ si, .{ .circle = .{ .c = .{ .x = 20, .y = 20 }, .r = 2.25 } } });
    _ = try api.act(.editSketch, .{ si, .{ .circle = .{ .c = .{ .x = 45, .y = 20 }, .r = 3.37 } } });
    try r.frames(2);
    const i = wasm_widgets.indexOf("fastener-holes") orelse return error.NoExtension;
    try std.testing.expect(wasm_widgets.ready(i));
    gui.showExtension(i);
    try r.frames(1);
    const steps = api.history().stepCount();

    // Clicked with M3 chosen, which is smaller: not made, and M4 offered.
    try r.clickAt(api.screenOf(20.5, 20.3).?);
    try r.frames(4);
    try std.testing.expectEqual(steps, api.history().stepCount());
    try std.testing.expectEqual(0, m.panels.items[pi].part.fab.layers.len);
    try r.press("drawing.suggestion.take");
    try r.frames(2);
    try std.testing.expect(dvui.tagGet("drawing.suggestion.take") == null);
    try r.clickAt(api.screenOf(20.5, 20.3).?);
    try r.frames(4);
    try std.testing.expectEqual(steps + 1, api.history().stepCount());
    const made = m.panels.items[pi].part.fab.layers;
    const first = made[made.len - 1].source.holes;
    try std.testing.expectApproxEqAbs(4.5, layout.model.measure.mmOf(first.diameter), 1e-9);
    const places = try m.holePlaces(a, layout.model.refId(first.sketch));
    try std.testing.expectEqual(1, places.len);
    try std.testing.expectApproxEqAbs(20, places[0].x, 1e-6);
    try std.testing.expectApproxEqAbs(20, places[0].y, 1e-6);
    // Its size is the sheet's.
    const id = layout.model.refId(first.sketch);
    const b = m.bindings.items[m.bindingOf(.{ .hole = .{ .sketch = id, .size = .diameter } }).?];
    try std.testing.expectEqualStrings("=ISO_metric_coarse.M4.Clearance_normal", b.formula.source);
    const sheet = m.sheets.items[0].id;
    try api.act(.setSheetCell, .{ sheet, m.sheetRowNamed(sheet, "M4").?, m.sheetColumnNamed(sheet, "Clearance normal").?, "4.6" });
    try std.testing.expectApproxEqAbs(4.6, layout.model.measure.mmOf(m.holeSizeOf(id, .diameter).?), 1e-9);

    // An inch screw, whose name a formula cannot hold: by its cell.
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = api.screenOf(45, 20.4).? });
    try r.frames(4);
    try r.key(.s, .none);
    try r.frames(2);
    try r.clickAt(api.screenOf(45, 20.4).?);
    try r.frames(4);
    const layers = m.panels.items[pi].part.fab.layers;
    try std.testing.expectEqual(made.len + 1, layers.len);
    try std.testing.expectApproxEqAbs(0.2656 * 25.4, layout.model.measure.mmOf(layers[layers.len - 1].source.holes.diameter), 1e-6);
    // Undone with the next one shown under the pointer already.
    try r.run("edit.undo");
    try r.frames(2);
    try std.testing.expectEqual(steps + 2, api.history().stepCount());
    _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = api.screenOf(90, 20).? });
    try r.frames(4);
    try std.testing.expectEqual(layers.len - 1, m.panels.items[pi].part.fab.layers.len);
}

test "the HUD while drawing: how many, stepped and typed there; away with the tool" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    try r.run("file.new-drawing");
    try r.frames(4);
    const tools = @import("sketch/tools.zig");
    const place = @import("sketch/place.zig");
    const before = .{ tools.options.sides, place.sk_auto };
    defer tools.options.sides, place.sk_auto = before;
    tools.options.sides = 6;
    place.sk_auto = .{};
    api.chooseTool("polygon");
    try r.frames(2);
    try r.press("sketch.count.more");
    try std.testing.expectEqual(7, tools.options.sides);
    try r.press("sketch.count.fewer");
    try r.press("sketch.count.fewer");
    try r.field("polygon.sides", "8");
    try std.testing.expectEqual(8, tools.options.sides);
    try r.press("auto-constraints.join-to-points");
    try std.testing.expectEqual(.apply, place.sk_auto.join);
    try r.key(.escape, .none);
    try r.frames(2);
    try std.testing.expect(dvui.tagGet("sketch.count.more") == null);
}

test "canvas values typed: a shape's width and height, a circle's one for both, + and [ ] while it is drawn; the view's keys otherwise" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(2);
    const m = api.model();
    const before = .{ gui.shape_kind, gui.shape_sides };
    defer gui.shape_kind, gui.shape_sides = before;
    const S = struct {
        fn at(x: f64, y: f64) dvui.Point.Physical {
            return api.toScreen(.{ .x = x, .y = y }).?;
        }
        fn begin(run: *Run, kind: @TypeOf(gui.shape_kind)) !void {
            // (On the canvas, not in the shape made last.)
            try run.select("Canvas");
            gui.shape_kind = kind;
            try run.run("tool.add-shape");
            try run.clickAt(at(10, 10));
            _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = at(30, 25) });
            try run.frames(2);
        }
        fn type_(run: *Run, text: []const u8) !void {
            try dvui.testing.writeText(text);
            try run.frames(2);
        }
    };
    const steps = api.history().stepCount();
    try S.begin(&r, .rect);
    try r.key(.tab, .none);
    try r.key(.tab, .none);
    try S.type_(&r, "1in");
    try r.key(.tab, .none);
    try S.type_(&r, "12.5");
    try r.key(.enter, .none);
    try r.frames(4);
    const p = m.panels.items[m.panels.items.len - 1];
    try std.testing.expectApproxEqAbs(25.4, p.wMm(), 1e-6);
    try std.testing.expectApproxEqAbs(12.5, p.hMm(), 1e-6);
    try std.testing.expectEqual(steps + 1, api.history().stepCount());
    // A circle: one value is both.
    try S.begin(&r, .circle);
    try r.key(.tab, .none);
    try r.key(.tab, .none);
    try S.type_(&r, "40");
    try r.key(.enter, .none);
    try r.frames(4);
    const c = m.panels.items[m.panels.items.len - 1];
    try std.testing.expectApproxEqAbs(40, c.wMm(), 1e-6);
    try std.testing.expectApproxEqAbs(40, c.hMm(), 1e-6);
    // [ and ]: a polygon's sides; + a size, and no zoom of the view.
    gui.shape_sides = 6;
    try S.begin(&r, .polygon);
    const zoom = @import("doc.zig").state.view.ppm;
    try r.key(.right_bracket, .none);
    try r.key(.right_bracket, .none);
    try std.testing.expectEqual(8, gui.shape_sides);
    try r.key(.equal, .none);
    try r.frames(2);
    try std.testing.expectEqual(zoom, @import("doc.zig").state.view.ppm);
    try r.key(.escape, .none);
    try r.key(.escape, .none);
    try r.frames(2);
    try std.testing.expectEqual(steps + 2, api.history().stepCount());
}

test "zoom to where f64 ends: the same at any place, on curves and edges, near the origin and half a world away" {
    var r = try Run.start(@src());
    defer r.stop();
    const doc = @import("doc.zig");
    const navigate = @import("canvas/navigate.zig");
    const S = struct {
        /// The view asked for nearer than there is to see at (`x`, `y`), the
        /// pointer in its middle: held to what f64 shows there, and drawn.
        fn look(run: *Run, x: f64, y: f64) !void {
            api.setView(x, y, 1e30);
            const mid = api.toScreen(.{ .x = x, .y = y }).?;
            _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = .{ .x = mid.x + 1, .y = mid.y } });
            try run.frames(3);
            const v = doc.state.view;
            try std.testing.expectApproxEqRel(navigate.nearest(x, y), v.ppm, 1e-9);
            // A pixel there is still ten places an f64 tells apart.
            const px = 1 / v.ppm;
            const away = @max(100, @abs(x), @abs(y));
            try std.testing.expect(px >= 9 * std.math.floatEpsAt(f64, away) / 2);
        }
    };
    for ([_][]const u8{ "hp15c", "shapes", "turned" }) |name| {
        api.openNamed(name);
        try r.frames(5);
        // On its panels' outlines and the shapes'.
        const m = api.model();
        for (m.panels.items) |p| {
            const o = m.posOf(p);
            try S.look(&r, o.x, o.y);
            try S.look(&r, o.x + p.wMm(), o.y + p.hMm() / 2);
        }
        try S.look(&r, 20, 30);
    }
    api.openNamed("hp15c");
    try r.frames(5);
    const far = 1.3e10;
    const at = api.model().posOf(api.model().panels.items[0]);
    _ = try api.act(.movePanel, .{ @as(usize, 0), .{ .x = at.x + far, .y = at.y } });
    try r.frames(5);
    try S.look(&r, at.x + far, at.y);
    api.setView(at.x + far + 20, at.y + 20, 20);
    try r.frames(3);
    try std.testing.expectEqual(20, doc.state.view.ppm);
    const a = api.toScreen(.{ .x = at.x + far + 20, .y = 0 }).?;
    const b = api.toScreen(.{ .x = at.x + far + 21, .y = 0 }).?;
    try std.testing.expectApproxEqAbs(20, b.x - a.x, 1e-3);
}

test "copy and paste on a canvas: shapes by themselves, a group and its copy two of one tile, exploded its own; cut goes when pasted" {
    var r = try Run.start(@src());
    defer r.stop();
    try r.key(.m, .none);
    try r.key(.c, .none);
    try r.frames(3);
    const S = struct {
        fn at(x: f64, y: f64) dvui.Point.Physical {
            return api.toScreen(.{ .x = x, .y = y }).?;
        }
        fn move(run: *Run, x: f64, y: f64) !void {
            _ = try dvui.currentWindow().addEventMouseMotion(.{ .pt = at(x, y) });
            try run.frames(4);
        }
    };
    const m = api.model();
    const near = std.testing.expectApproxEqAbs;
    const pi = try api.act(.addShape, .{ 0, .none, .round_rect, .{ .x0 = 0, .y0 = 0, .x1 = 40, .y1 = 30 }, 0 });
    try api.act(.setPanelPromoted, .{ pi, true });
    const panel = m.panels.items[pi].id;
    try r.frames(3);
    // A panel, copied by its corner and clicked down elsewhere.
    try r.clickAt(S.at(20, 25));
    try std.testing.expectEqual(pi, api.context().panel);
    try S.move(&r, 1, 1);
    try r.key(.c, .lcontrol);
    try S.move(&r, 60, 0);
    try r.key(.v, .lcontrol);
    try r.frames(3);
    try r.clickAt(S.at(60, 0));
    try r.frames(6);
    try std.testing.expectEqual(2, m.panels.items.len);
    const other = m.panels.items[1].id;
    try near(@as(f64, 60), m.placeOf(other).x, 1e-6);
    try near(@as(f64, 0), m.placeOf(other).y, 1e-6);
    try std.testing.expectEqual(1, api.context().panel);
    // Two of a figure on it, grouped.
    const f = try api.act(.addFigure, .{ @as([]const u8, "Square"), &.{.{ .subpaths = &.{.{ .segments = &.{
        .{ .line = .{ .{ .x = 0, .y = 0 }, .{ .x = 4, .y = 0 } } },
        .{ .line = .{ .{ .x = 4, .y = 0 }, .{ .x = 4, .y = 4 } } },
        .{ .line = .{ .{ .x = 4, .y = 4 }, .{ .x = 0, .y = 4 } } },
    }, .closed = true }}, .fill = .{ .r = 0, .g = 0, .b = 0 } }}, @as([]const u8, "") });
    var ids: [2]layout.model.ObjectId = undefined;
    for (&ids, 0..) |*id, i| {
        const k = try api.act(.placeFigureOnPanel, .{ pi, f, .{ .x = 5 + 6 * @as(f64, @floatFromInt(i)), .y = 5 }, 4 });
        id.* = m.panels.items[pi].content.art.items[k].id;
    }
    _ = try api.act(.makeGroup, .{ @as([]const layout.model.ObjectId, &ids), @as([]const u8, "Pair") });
    try r.frames(3);
    try r.clickAt(S.at(7, 7));
    try std.testing.expect(api.context() == .group);
    try S.move(&r, 5, 5);
    try r.key(.d, .lcontrol);
    // Off a panel it has nowhere to go; on one, two of one tile.
    try S.move(&r, 5, 15);
    try r.frames(3);
    try r.clickAt(S.at(5, 15));
    try r.frames(6);
    const tiles = &m.panels.items[pi].content.tiles;
    try std.testing.expectEqual(2, tiles.items.len);
    try near(tiles.items[0].at.y + 10, tiles.items[1].at.y, 1e-6);
    const copy = api.context().tile;
    try std.testing.expectEqual(layout.model.refId(tiles.items[1].tile), copy);
    try std.testing.expectEqual(m.tileConst(layout.model.refId(tiles.items[0].tile)).protoId(), m.tileConst(copy).protoId());
    // Exploded: a group of its own; the other as it was.
    try r.run("edit.explode");
    try r.frames(3);
    try std.testing.expect(api.context() == .group);
    try std.testing.expectEqual(1, tiles.items.len);
    // Cut, it stays until it is pasted: on the other panel, the same group.
    const g = api.context().group;
    try S.move(&r, 5, 15);
    try r.key(.x, .lcontrol);
    try r.frames(2);
    try std.testing.expect(m.group(g) != null);
    try r.key(.v, .lcontrol);
    try S.move(&r, 70, 10);
    try r.clickAt(S.at(70, 10));
    try r.frames(6);
    try std.testing.expectEqual(g, api.context().group);
    const l = m.locate(m.group(g).?.members.items[0].id()).?.art;
    try std.testing.expectEqual(other, m.panels.items[l.panel].id);
    // One step each to undo.
    for (0..2) |_| try r.run("edit.undo");
    try std.testing.expectEqual(2, m.panels.items[m.panelIndex(panel).?].content.tiles.items.len);
}
