//! Prompts: a small window over the document that asks one thing, answered
//! with its button or Enter, put away with Cancel or Esc.
//!
//! - `Dialog` is the window, its keys and its buttons, whatever it asks.
//!   **Nothing else draws a prompt's window** (`prompts_test.zig`).
//! - `question` says something and offers buttons, each with a handler of
//!   its own (`button_handlers`).
//! - `line` asks for one line of text.
//! - `ask` asks for a file: the system's file dialog where there is one,
//!   else a name typed. **Every file Graven opens, imports, saves or
//!   exports is asked for here** (Mnemopyx, 2026-12-26: there were four
//!   prompts, and buttons that did nothing where the system has no
//!   dialog): a new one is a `Kind` and its `Spec`.

const std = @import("std");
const builtin = @import("builtin");
const dvui = @import("dvui");
const fitted = @import("fitted.zig");
const platform = @import("graven_platform");
const layout = @import("graven_layout");
const app = @import("main.zig");
const doc = @import("doc.zig");
const i18n = @import("i18n.zig");
const keymap = @import("keymap.zig");
const redraw = @import("redraw.zig");
const programs = @import("programs.zig");
const refs3d = @import("refs3d.zig");
const figure_props = @import("figure_props.zig");
const canvas_run = @import("canvas/run.zig");
const canvas_images = @import("canvas/images.zig");
const sheet_view = @import("sheet/root.zig");
const settings_view = @import("settings/root.zig");
const words = @import("words.zig");
const kact = keymap.act;
const kmode = keymap.mode;

/// A prompt's window. Its rectangle is in it, so it stays where it is from
/// `begin` to `end`:
///
///     var d: Dialog = undefined;
///     if (!d.begin(@src(), "dialog.thing", "Title", .{})) return;
///     defer d.end();
///     // … what it asks …
///     switch (d.buttons("apply")) { .open => {}, .cancelled => …, .given => … }
///
/// Enter gives its answer and Esc puts it away, wherever in it the keyboard
/// is, but on one of its buttons Enter presses that.
pub const Dialog = struct {
    rect: dvui.Rect,
    fw: *dvui.FloatingWindowWidget,
    body: *dvui.BoxWidget,
    group: app.SavedGroup,
    go: bool = false,
    cancel: bool = false,

    pub const Options = struct {
        /// The least it is: it grows to hold what is in it.
        w: f32 = 460,
        h: f32 = 185,
        /// From the top of the window's middle region; null: in its middle.
        top: ?f32 = null,
        /// Which of the overlays it is (`app.overlayOptions`).
        overlay: usize = 12,
        /// Nothing else answers until it is answered.
        modal: bool = false,
    };
    pub const Answer = enum { open, cancelled, given };

    /// `group`: its elements' (`elements.zig`). False where there is no
    /// room for it: nothing was begun.
    pub fn begin(d: *Dialog, src: std.builtin.SourceLocation, group: []const u8, title: []const u8, o: Options) bool {
        const c = app.region_rect;
        if (c.w <= 0 or c.h <= 0) return false;
        const opts = app.overlayOptions(o.overlay).override(.{ .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) } });
        const least = fitted.needed(src, opts) orelse dvui.Size{};
        const w = @max(o.w, least.w);
        const h = @max(o.h, least.h);
        d.* = .{ .rect = .{ .x = c.x + (c.w - w) / 2, .y = c.y + (o.top orelse (c.h - h) / 2), .w = w, .h = h }, .group = app.pushGroup(group), .fw = undefined, .body = undefined };
        d.fw = dvui.floatingWindow(src, .{ .rect = &d.rect, .resize = .none, .modal = o.modal }, opts);
        shown = d.fw.data().id;
        d.body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
        dvui.labelNoFmt(@src(), title, .{}, .{ .font = dvui.Font.theme(.heading) });
        // The keyboard on one of its buttons when last drawn.
        const on_button = dvui.dataGet(null, d.fw.data().id, "on_button", bool) orelse false;
        for (dvui.events()) |*e| {
            const inv = keymap.match1(e, kmode("dialog")) orelse continue;
            switch (inv.action) {
                kact("dialog.confirm") => if (on_button) continue else {
                    d.go = true;
                },
                kact("dialog.cancel") => d.cancel = true,
                else => continue,
            }
            e.handle(@src(), d.fw.data());
        }
        return true;
    }

    /// A row of its buttons, by their names in its group; `enter`, the one
    /// Enter presses, stands out.
    fn row(d: *Dialog, names: []const []const u8, enter: ?[]const u8) void {
        var r = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 8 } });
        defer r.deinit();
        var on_button = false;
        for (names) |name| {
            var data: dvui.WidgetData = undefined;
            const first = if (enter) |n| std.mem.eql(u8, n, name) else false;
            app.keyButton(@src(), name, 0, .{ .style = if (first) .highlight else null, .data_out = &data });
            if (dvui.focusedWidgetId() == data.id) on_button = true;
        }
        dvui.dataSet(null, d.fw.data().id, "on_button", on_button);
    }

    /// The keyboard to its widget `id`: the prompt's window takes the keys,
    /// so Enter and Esc reach it.
    pub fn focus(d: *Dialog, id: dvui.Id) void {
        dvui.focusSubwindow(d.fw.data().id, null);
        dvui.focusWidget(id, d.fw.data().id, null);
    }

    /// Its buttons, Cancel and `confirm` (their names in its group), and
    /// what it was answered in this frame.
    pub fn buttons(d: *Dialog, confirm: []const u8) Answer {
        d.row(&.{ "cancel", confirm }, confirm);
        // Its buttons as Enter and Esc: the answer pressed.
        if (app.dialogAnswered(kact("dialog.confirm"))) d.go = true;
        if (app.dialogAnswered(kact("dialog.cancel"))) d.cancel = true;
        if (!d.cancel and !d.go) return .open;
        redraw.ask();
        return if (d.cancel) .cancelled else .given;
    }

    pub fn end(d: *Dialog) void {
        d.body.deinit();
        d.fw.deinit();
        app.popGroup(d.group);
    }
};

/// The window of the prompt last drawn.
var shown: ?dvui.Id = null;

/// Whether the keyboard is in a prompt, so nothing behind it takes keys.
pub fn hasKeyboard() bool {
    return shown != null and dvui.focusedSubwindowId() == shown.?;
}

pub const Line = struct {
    group: []const u8,
    title: []const u8,
    /// What the line is, before it.
    label: []const u8,
    initial: []const u8 = "",
    /// Said under it.
    note: ?[]const u8 = null,
    /// Its button.
    confirm: []const u8,
    /// Tells its text from another's asked for in the same place.
    id_extra: usize = 0,
    /// Just opened: the line takes the keyboard.
    new: *bool,
    window: Dialog.Options = .{},
};

/// A line of text asked for, each frame until it is answered.
pub fn line(src: std.builtin.SourceLocation, l: Line) union(Dialog.Answer) { open, cancelled, given: []const u8 } {
    var d: Dialog = undefined;
    if (!d.begin(src, l.group, l.title, l.window)) return .open;
    defer d.end();
    var text: []const u8 = "";
    {
        var r = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        defer r.deinit();
        app.propName(l.label);
        var te = fitted.entry(@src(), .{ .text_initial = l.initial }, .{ .expand = .horizontal, .id_extra = l.id_extra });
        defer te.deinit();
        if (l.new.*) {
            d.focus(te.data().id);
            // What it starts with is chosen: typing takes its place.
            const sel = te.textLayout.selection;
            sel.start = 0;
            sel.end = te.textGet().len;
            sel.cursor = sel.end;
        }
        l.new.* = false;
        if (te.enter_pressed) d.go = true;
        text = dvui.currentWindow().arena().dupe(u8, std.mem.trim(u8, te.textGet(), " ")) catch "";
    }
    if (l.note) |n| dvui.labelNoFmt(@src(), n, .{}, .{ .font = words.font(.small), .color_text = .{ .color = words.ink(.quiet) } });
    return switch (d.buttons(l.confirm)) {
        .open => .open,
        .cancelled => .cancelled,
        .given => if (text.len == 0) .open else .{ .given = text },
    };
}

pub const Question = struct {
    group: []const u8,
    title: []const u8,
    /// What it says, a line each.
    says: []const []const u8,
    /// What it is about, a line each, set in under that.
    list: []const []const u8 = &.{},
    /// Its buttons, by their names in its group; each has a handler, which
    /// puts the prompt away.
    buttons: []const []const u8,
    /// The one Enter presses; none where no answer is safe to give without
    /// reading.
    enter: ?[]const u8,
    /// The one Esc presses: what leaves everything as it is.
    escape: []const u8,
    w: f32 = 640,
    overlay: usize,
};

/// Something said that is to be answered before anything else goes on, each
/// frame until one of its buttons' handlers puts it away.
pub fn question(src: std.builtin.SourceLocation, q: Question) void {
    const lines: f32 = @floatFromInt(q.says.len + q.list.len);
    var d: Dialog = undefined;
    if (!d.begin(src, q.group, q.title, .{ .w = q.w, .h = 113 + lines * 27, .overlay = q.overlay, .modal = true })) return;
    defer d.end();
    for (q.says, 0..) |t, k| dvui.labelNoFmt(@src(), t, .{}, .{ .id_extra = k, .margin = .{ .y = if (k == 0) 6 else 0 } });
    for (q.list, 0..) |t, k| dvui.labelNoFmt(@src(), t, .{}, .{ .id_extra = k, .margin = .{ .x = 12 } });
    d.row(q.buttons, q.enter);
    const pressed = if (d.cancel) q.escape else if (d.go) q.enter orelse return else return;
    const a = dvui.currentWindow().arena();
    app.pushButtonEvent(std.fmt.allocPrint(a, "{s}.{s}", .{ q.group, pressed }) catch return, 0);
}

// Files ------------------------------------------------------------------------

/// What a file is asked for.
pub const Kind = enum {
    open,
    save_as,
    install_extension,
    import_text,
    import_sheet,
    import_figure,
    replace_figure,
    import_model,
    import_program,
    import_colours,
    import_image,
    place_image,
    open_profile,
    export_part,
    export_sheet,
    export_3mf,
    export_mesh,
    export_svg,
    export_drawing,
    export_drawing_outlined,
};

const Spec = struct {
    /// US English (`i18n.text`), of the prompt; the system's dialog has it
    /// too.
    title: Text,
    /// The files it takes, and what they are called.
    filters: []const []const u8,
    files: []const u8,
    /// Its button (`dialog.file.*`).
    button: []const u8 = "import",
    /// A file is written: the name to start with.
    write: ?*const fn () []const u8 = null,
    done: *const fn (path: []const u8) void,

    const Text = union(enum) { is: []const u8, of: *const fn () []const u8 };
};

const graven_files = [_][]const u8{"*" ++ app.doc_ext};
const svg_files = [_][]const u8{"*.svg"};

fn spec(kind: Kind) Spec {
    return switch (kind) {
        .open => .{ .title = .{ .is = "Open a document (a .gnf)" }, .filters = &graven_files, .files = "Graven documents", .button = "open", .done = app.openFile },
        .save_as => .{ .title = .{ .is = "Save the document as" }, .filters = &graven_files, .files = "Graven documents", .button = "save", .write = app.saveAsName, .done = app.saveAs },
        .install_extension => .{ .title = .{ .is = "Install an extension (its .zip)" }, .filters = &.{"*.zip"}, .files = "Graven extensions", .button = "use", .done = settings_view.installFrom },
        .import_text => .{ .title = .{ .of = app.importTitle }, .filters = &.{ "*.rtf", "*.txt" }, .files = "RTF or plain text", .done = app.importText },
        .import_sheet => .{ .title = .{ .of = sheet_view.sheetImportTitle }, .filters = &.{ "*.csv", "*.tsv", "*.txt", "*.xlsx" }, .files = "CSV tables or Excel workbooks", .done = sheet_view.importSheet },
        .import_figure => .{ .title = .{ .is = "Import a figure from an SVG file" }, .filters = &svg_files, .files = "SVG drawings", .done = figure_props.importFigure },
        .replace_figure => .{ .title = .{ .is = "Replace the figure's drawing from an SVG file" }, .filters = &svg_files, .files = "SVG drawings", .done = figure_props.replaceFigureFrom },
        .import_model => .{ .title = .{ .is = "Import a 3D model from a STEP, STL or 3MF file" }, .filters = &.{ "*.step", "*.stp", "*.stl", "*.3mf" }, .files = "STEP (or STL, 3MF) files", .done = refs3d.addReference3d },
        .import_program => .{ .title = .{ .is = "Import a machine program (G-code) to simulate" }, .filters = &.{ "*.gcode", "*.gco", "*.g", "*.nc", "*.gc", "*.3mf" }, .files = "G-code (Marlin, Klipper, GRBL), or a Bambu .gcode.3mf", .done = programs.importProgram },
        .import_colours => .{ .title = .{ .is = "Import colors: a palette (Adobe .ase, GIMP .gpl, or a CSV of names and colors)" }, .filters = &.{ "*.ase", "*.gpl", "*.csv", "*.txt" }, .files = "Palettes (Adobe swatch exchange, GIMP, CSV)", .done = app.importColours },
        .import_image => .{ .title = .{ .is = "Import an image" }, .filters = &layout.model.ImageFormat.patterns, .files = images, .done = imageImported },
        .place_image => .{ .title = .{ .is = "Place reference image" }, .filters = &layout.model.ImageFormat.patterns, .files = images, .button = "place", .done = canvas_images.placeImage },
        .open_profile => .{ .title = .{ .is = "The screen's color profile (an ICC file)" }, .filters = &.{ "*.icc", "*.icm" }, .files = "ICC profiles", .button = "use", .done = app.useScreenProfile },
        .export_part => .{ .title = .{ .is = "Export the part, self-contained (its images and STEP files in it), to share" }, .filters = &graven_files, .files = "Graven parts", .button = "export", .write = app.selfContainedName, .done = app.exportSelfContained },
        .export_sheet => .{ .title = .{ .is = "Export the sheet as CSV, or every sheet as Excel (.xlsx)" }, .filters = &.{ "*.csv", "*.xlsx" }, .files = "CSV (this sheet) or Excel workbook (every sheet)", .button = "export", .write = sheet_view.sheetExportName, .done = sheet_view.exportSheet },
        .export_3mf => .{ .title = .{ .is = "Export the panel as 3MF (its fabrication layers)" }, .filters = &.{"*.3mf"}, .files = "3MF files", .button = "export", .write = app.threeMfName, .done = app.exportThreeMf },
        .export_mesh => .{ .title = .{ .is = "Export the 3D view as glTF (.glb, .gltf) or OBJ, in its colors" }, .filters = &.{ "*.glb", "*.gltf", "*.obj" }, .files = "glTF (.glb, .gltf) or OBJ", .button = "export", .write = app.meshExportName, .done = app.exportMesh },
        .export_svg => .{ .title = .{ .of = app.svgExportTitle }, .filters = &svg_files, .files = "SVG drawings", .button = "export", .write = app.svgExportName, .done = app.exportSvg },
        .export_drawing => .{ .title = .{ .is = "Export the drawing as SVG (centerlines)" }, .filters = &svg_files, .files = "SVG drawings", .button = "export", .write = app.drawingSvgName, .done = app.exportDrawingCentrelines },
        .export_drawing_outlined => .{ .title = .{ .is = "Export the drawing as SVG (strokes outlined)" }, .filters = &svg_files, .files = "SVG drawings", .button = "export", .write = app.drawingSvgName, .done = app.exportDrawingOutlined },
    };
}

const images = "Images (" ++ layout.model.ImageFormat.names ++ ")";

/// The file being asked for.
var asked: ?Kind = null;
/// The prompt has just opened.
var new = false;
/// It is the system's dialog, shown by the prompt's next frame.
var by_system = false;
/// Frames still to draw before the system's file dialog opens, so what
/// asked for it (a menu) has gone from the screen while it holds the frame.
var frames_first: u8 = 0;
/// The fill style an image being imported is to paint; none: the image is
/// chosen in the Browser.
var image_for: ?layout.model.ObjectId = null;

/// Asks for a file; what is chosen goes to its kind's `Spec.done`.
pub fn ask(kind: Kind) void {
    // What is being tried is no part of the document yet: let go now, so
    // the canvas is laid out without it by the time a file is named.
    canvas_run.settle();
    asked = kind;
    new = true;
    by_system = systemDialog();
    frames_first = 3;
    image_for = null;
}

/// Asks for an image file, for the document to keep: to paint fill style
/// `style`, or chosen in the Browser.
pub fn askForImage(style: ?layout.model.ObjectId) void {
    ask(.import_image);
    image_for = style;
}

pub fn isOpen() bool {
    return asked != null;
}

/// Whether the system has a file dialog to show: Windows' and macOS's own;
/// on Linux, one of the programs tinyfiledialogs runs (zenity, kdialog …)
/// on the path. Never under the GUI's tests.
pub fn systemDialog() bool {
    if (comptime builtin.is_test or !dvui.useTinyFileDialogs) return false;
    if (comptime platform.has_file_dialogs) return true;
    const cached = struct {
        var known: ?bool = null;
    };
    if (cached.known) |k| return k;
    const found = platform.installed(dvui.io, &.{ "zenity", "kdialog", "qarma", "matedialog", "yad" });
    cached.known = found;
    return found;
}

/// The file prompt, each frame while a file is asked for.
pub fn draw() void {
    const kind = asked orelse return;
    const s = spec(kind);
    const title = i18n.text(switch (s.title) {
        .is => |t| t,
        .of => |f| f(),
    });
    const path = if (by_system) blk: {
        // The system's dialog, in place of Graven's prompt; it holds the
        // frame while open, so a few are drawn first (the menu closed).
        redraw.ask();
        if (frames_first > 0) {
            frames_first -= 1;
            return;
        }
        const a = dvui.currentWindow().arena();
        const got = if (s.write) |name|
            dvui.dialogNativeFileSave(a, .{ .title = title, .path = name(), .filters = s.filters, .filter_description = s.files })
        else
            dvui.dialogNativeFileOpen(a, .{ .title = title, .filters = s.filters, .filter_description = s.files });
        break :blk (got catch null) orelse return putAway();
    } else switch (line(@src(), .{
        .group = "dialog.file",
        .title = title,
        .label = "File",
        .initial = if (s.write) |name| name() else "",
        .confirm = s.button,
        .id_extra = @backingInt(kind),
        .new = &new,
    })) {
        .open => return,
        .cancelled => return putAway(),
        .given => |p| p,
    };
    asked = null;
    canvas_run.settle();
    if (s.write != null) app.makeFolderFor(path);
    s.done(path);
}

/// Nothing was chosen: nor does what waited for a save go on.
fn putAway() void {
    asked = null;
    app.after_save = null;
}

fn imageImported(path: []const u8) void {
    canvas_images.importImage(path, if (image_for) |id| .{ .fill = id } else .browser);
}
