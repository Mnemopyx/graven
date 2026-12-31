//! Graven's actions, modes and default keys (the machinery is
//! `actions.zig`), and matching DVUI's key and text events against them.
//!
//! Action names are message IDs too: the interface's labels for them will
//! come from a translation catalogue keyed by these names.
//!
//! Each place in the GUI that takes keys asks for the action its event
//! means in the mode (or modes, innermost first) it serves, and does it;
//! where it is asked keeps the keyboard's focus as it was. The modes active
//! now (`stack`) let a mode that takes typed text keep the unchorded
//! printable keys of the modes around it.

const std = @import("std");
const elements = @import("elements.zig");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const actions = @import("actions.zig");
const kb = @import("graven_keys");
const SkTool = @import("sketch/tools.zig").SkTool;
const maturity = @import("maturity.zig");

pub const Direction = actions.Direction;

const M = actions.ModeDef;
const A = actions.ActionDef;
const B = actions.BindDef;

pub const modes = [_]M{
    .{ .name = "global", .kind = .root, .allows = &.{ "file", "edit", "panes", "views", "tools", "help", "ribbon.actions" } },
    // Prompts and small windows over the rest: Enter and Esc. One with a
    // text field takes typed text.
    .{ .name = "dialog", .kind = .dialog, .lifetime = .until_left, .parent = "global", .takes_text = true, .allows = &.{"dialog"} },
    .{ .name = "dialog.calibrate-size", .kind = .dialog, .lifetime = .until_left, .parent = "global", .extends = "dialog", .allows = &.{"dialog.calibrate-size"} },
    // The view of the canvas, a sketch or a panel being edited: zoom.
    // Layered on those major modes; its unchorded keys give way to typing.
    .{ .name = "view", .kind = .minor, .parent = "global", .allows = &.{ "view", "views", "fab", "browser" } },
    // No document yet.
    .{ .name = "start", .kind = .major, .parent = "global", .allows = &.{"start"} },
    // A new part, before it is started with a canvas or a sketch.
    .{ .name = "part-start", .kind = .major, .parent = "global", .allows = &.{ "part-start", "views" } },
    // The canvas, and what nests in it.
    .{ .name = "canvas", .kind = .major, .parent = "global", .allows = &.{ "edit", "canvas.object", "canvas.tile", "canvas.tool", "level", "tool", "ribbon", "views" } },
    // A manufacturing plan's view: its program played back.
    .{ .name = "plan", .kind = .major, .parent = "global", .allows = &.{ "plan", "program", "views" } },
    // Engagement points near the pointer (or one locked onto).
    .{ .name = "canvas.engage", .kind = .sub, .parent = "canvas", .allows = &.{"canvas.engage"} },
    .{ .name = "canvas.selection", .kind = .sub, .parent = "canvas", .allows = &.{"canvas.selection"} },
    // The constraints for the object chosen (K with one chosen), while
    // their pop-up is open.
    .{ .name = "canvas.constrain-menu", .kind = .sub, .parent = "canvas", .allows = &.{"constrain-menu"} },
    // The constraints for the containers chosen (K with them chosen),
    // while their pop-up is open.
    .{ .name = "canvas.constrain-objects", .kind = .sub, .parent = "canvas", .allows = &.{"constrain-objects"} },
    // A dimension picked: its lock.
    .{ .name = "canvas.dimension", .kind = .sub, .parent = "canvas", .allows = &.{"constraint"} },
    .{ .name = "canvas.flow", .kind = .sub, .lifetime = .until_left, .parent = "canvas", .takes_text = true, .allows = &.{ "canvas.flow", "text" } },
    // Choosing a case (Ctrl+Space in a flow): a digit picks one, Space goes
    // back to the case before.
    .{ .name = "canvas.flow.case-picker", .kind = .sub, .lifetime = .until_left, .parent = "canvas.flow", .takes_text = true, .allows = &.{"canvas.flow.case-picker"} },
    // The caret in a table's cell (a table in a flow): its keys first.
    .{ .name = "canvas.flow.table", .kind = .sub, .lifetime = .until_left, .parent = "canvas.flow", .takes_text = true, .allows = &.{"text.table"} },
    .{ .name = "canvas.equation", .kind = .sub, .lifetime = .until_left, .parent = "canvas", .takes_text = true, .allows = &.{"canvas.equation"} },
    .{ .name = "canvas.equation.head", .kind = .sub, .parent = "canvas.equation", .allows = &.{"canvas.equation.head"} },
    // The expression line under the canvas.
    .{ .name = "expression-line", .kind = .sub, .parent = "canvas", .takes_text = true, .allows = &.{"expression-line.tab"} },
    .{ .name = "expression-line.completion", .kind = .sub, .parent = "expression-line", .allows = &.{"expression-line.completion"} },
    .{ .name = "expression-line.run", .kind = .sub, .parent = "expression-line", .allows = &.{"expression-line.run"} },
    // A sheet's view: its cells shown as the glyphics they set, moving
    // between them, and typing starting an edit.
    .{ .name = "sheet", .kind = .major, .parent = "global", .takes_text = true, .allows = &.{"sheet"} },
    // A sheet's cell in edit mode: its markup typed, in an editor.
    .{ .name = "sheet.edit", .kind = .sub, .parent = "sheet", .takes_text = true, .allows = &.{"sheet"} },
    // A panel's grid instances being placed.
    .{ .name = "panel-edit", .kind = .major, .lifetime = .until_left, .parent = "global", .allows = &.{"panel-edit"} },
    // A sketch being drawn and constrained, and its summary.
    .{ .name = "sketch", .kind = .major, .lifetime = .until_left, .parent = "global", .allows = &.{ "sketch.tab", "sketch.cancel", "sketch.finish", "sketch.delete", "edit", "sketch.select-all", "sketch.constraint", "sketch.tool", "sketch.ink", "sketch.stroke-tool", "sketch.fill-tool", "sketch.fill", "sketch.caption", "sketch.connect", "sketch.divide", "sketch.end", "sketch.show", "sketch.palette", "sketch.transform", "sketch.magnify", "polygon", "tessellate" } },
    // Something being drawn, in a sketch or on the canvas: its keys come
    // before theirs and the view's, only while there is something for them.
    .{ .name = "drawing", .kind = .sub, .lifetime = .until_left, .parent = "global", .allows = &.{"drawing"} },
    .{ .name = "sketch.summary", .kind = .sub, .parent = "sketch", .allows = &.{"sketch.summary"} },
    // Text being typed somewhere, the canvas or a field (whatever asked
    // for text input last frame): the digraph key, and the two characters
    // after it.
    // The Browser, while it has the keyboard (after a choice in it): its
    // rows walked by the arrows; keys it does not take reach the canvas.
    .{ .name = "browser", .kind = .minor, .parent = "global", .allows = &.{"browser"} },
    .{ .name = "text-entry", .kind = .minor, .parent = "global", .allows = &.{"text"} },
    .{ .name = "digraph", .kind = .sub, .lifetime = .until_left, .parent = "text-entry", .takes_text = true, .allows = &.{"digraph"} },
};

pub const action_defs = [_]A{
    // Done by the properties pane's buttons (virtual keys: a button's id
    // is its action's name, see elements.zig), on the context.
    .{ .name = "track.make-tracks" },
    .{ .name = "flow-style.update-style-for-all-flows" },
    .{ .name = "flow-style.clear-overrides" },
    .{ .name = "flow-style.save-as-template" },
    .{ .name = "track.remove" },
    .{ .name = "track.name-tiles" },
    // A panel's keys named in order: its tracks in turn, each flow's keys.
    .{ .name = "panel.name-tiles" },
    .{ .name = "track.flow.show" },
    .{ .name = "track.flow.join-after" },
    .{ .name = "track.flow.take-out" },
    .{ .name = "flows.new" },
    .{ .name = "flow.remove" },
    .{ .name = "flow.open" },
    .{ .name = "flow.make-independent" },
    .{ .name = "flow.export-rtf" },
    .{ .name = "panel.edit" },
    .{ .name = "panel.release" },

    // Bring every auto-hide pane in, or let them all go (a hot corner's).
    .{ .name = "panes.toggle-auto" },
    // The document's views: a new one beside the active one, closing it,
    // filling the window with it, the next one.
    .{ .name = "views.split-across" },
    .{ .name = "views.split-down" },
    .{ .name = "views.close" },
    .{ .name = "views.maximize" },
    .{ .name = "views.next", .repeat = true, .param = .int },
    // The tab after (arg 1) or before (-1) in the active view's window.
    .{ .name = "views.tab-next", .repeat = true, .param = .int },
    // The active view's tab to the next window (0) or the one before (1);
    // with one window, split off beside it.
    .{ .name = "views.move-tab", .param = .int },
    // A paged context's pages: arg 0 one page, 1 to the first or last.
    .{ .name = "views.page-prev", .repeat = true, .param = .int },
    .{ .name = "views.page-next", .repeat = true, .param = .int },
    // To the cell above (0), below (1), after (2) or before (3); 4 column
    // A, 5 A1, 6 the last cell used, 7 and 8 a page up and down, 9 Enter
    // (down, back to where a run of Tabs began), 10 Shift+Enter, 11 Tab,
    // 12 Shift+Tab (sheet_view.sheetMove).
    .{ .name = "sheet.move", .repeat = true, .param = .int },
    // To the edge of the data up (0), down (1), right (2), left (3).
    .{ .name = "sheet.jump", .repeat = true, .param = .int },
    // While editing, Left (3) and Right (2): the next cell when the edit
    // began by typing over the cell, else the caret's.
    .{ .name = "sheet.edit.arrow", .repeat = true, .param = .int },
    // Copy, cut, paste; fill down (0) or right (1); every cell.
    .{ .name = "sheet.copy" },
    .{ .name = "sheet.cut" },
    .{ .name = "sheet.paste" },
    .{ .name = "sheet.fill", .param = .int },
    .{ .name = "sheet.select-all" },
    // The block selected grown or shrunk a cell up (0), down (1), right
    // (2) or left (3); merging it (0: into one, 1: each row on its own;
    // a merged cell chosen: unmerged).
    .{ .name = "sheet.extend", .repeat = true, .param = .int },
    .{ .name = "sheet.merge", .param = .int },
    // The block selected emptied, one step (the sheets' controller); arg
    // 1 (Backspace): then the cell edited afresh.
    .{ .name = "sheet.clear", .param = .int },
    .{ .name = "sheet.insert", .param = .int },
    .{ .name = "sheet.delete", .param = .int },
    // Rows and columns frozen: 0 above and left of the chosen cell (or
    // unfrozen), 1 the first row, 2 the first column.
    .{ .name = "sheet.freeze", .param = .int },
    // What is held on the grid (a block moved, an edge dragged) let go of.
    .{ .name = "sheet.drag.cancel" },
    // The selected cell's edit mode (its markup), and back to display mode
    // (the glyphics it sets), dropping what was typed.
    .{ .name = "sheet.edit" },
    .{ .name = "sheet.edit.leave" },
    // The pane layouts (layouts.zig): the next one, the panes as they are
    // saved as a new one, this machine's changes to the one in use dropped.
    .{ .name = "panes.layout-next" },
    .{ .name = "panes.layout-save-as" },
    .{ .name = "panes.layout-reset" },
    // A new part (the owner, 2026-11-28: the first thing made; several
    // are open at once).
    .{ .name = "file.new" },
    // A new drawing: a sketch in its own space (in a new part, if none).
    .{ .name = "file.new-drawing" },
    // A new worksheet, open beside.
    .{ .name = "file.new-sheet" },
    // A manufacturing plan over every panel, ready to use, in 3D.
    .{ .name = "file.new-plan" },
    .{ .name = "file.open" },
    // The current part closed (asked about when unsaved).
    .{ .name = "file.close-part" },
    .{ .name = "file.save" },
    // Developer mode (maturity.zig): unfinished features shown, or not.
    .{ .name = "tools.developer-mode" },
    // The Settings space (settings/): its tab brought forward, or
    // a second one opened.
    .{ .name = "settings.open" },
    // Command search: the title bar's field focused (Mnemopyx, 2026-12-20).
    .{ .name = "tools.command-search" },
    // The title bar's Import and Export keys: their lists of formats.
    .{ .name = "app.import" },
    .{ .name = "app.export" },
    .{ .name = "settings.open-another" },
    // The object inspector (a developer tool: shown in developer mode).
    .{ .name = "tools.inspector" },
    // What each change signals, lit on the canvas (signals.zig).
    .{ .name = "tools.highlight-changes" },
    // What the links between scopes count (links_window.zig).
    .{ .name = "tools.links" },
    // Wasm widgets (prototype; developer mode only): a sample module's window.
    .{ .name = "tools.wasm-widgets" },
    // The Guide pane (plan 11): open or put away.
    .{ .name = "help.guide" },
    .{ .name = "file.save-as" },
    // The menu bar's items, each an action (Mnemopyx, 2026-12-20: every
    // command one action, so the menu bar can go; plan phase 1).
    .{ .name = "file.import-text" },
    .{ .name = "file.import-figure" },
    .{ .name = "file.import-model" },
    .{ .name = "file.import-program" },
    .{ .name = "file.import-legend-sheet" },
    .{ .name = "file.export-legend-sheet" },
    .{ .name = "file.export-part" },
    .{ .name = "file.export-3mf" },
    .{ .name = "file.export-mesh" },
    .{ .name = "file.export-drawing-svg" },
    .{ .name = "file.export-drawing-svg-outlined" },
    .{ .name = "file.export-svg" },
    .{ .name = "file.place-image" },
    .{ .name = "file.example-pc-keyboard" },
    .{ .name = "file.example-hp15c" },
    .{ .name = "file.quit" },
    // The Fonts window.
    .{ .name = "text.fonts" },
    // The canvas's grid shown or not; text construction shown or not.
    .{ .name = "view.grid" },
    .{ .name = "view.show-text-construction" },
    // The display windows: correction, and the screen's size measured.
    .{ .name = "view.display-correction" },
    .{ .name = "view.calibrate-screen-size" },
    // Pane layout `arg` (its index in the list) put in use; pane `arg`
    // pinned in or auto-hiding.
    .{ .name = "panes.use-layout", .param = .int },
    .{ .name = "panes.pin", .param = .int },
    .{ .name = "edit.undo", .repeat = true },
    // What is drawn, chosen (clipboard.zig).
    .{ .name = "edit.cut" },
    .{ .name = "edit.copy" },
    .{ .name = "edit.paste" },
    .{ .name = "edit.duplicate" },
    .{ .name = "edit.group" },
    .{ .name = "edit.explode" },
    .{ .name = "edit.redo", .repeat = true },

    // Zoom to fit the context (the selection, else what holds it).
    .{ .name = "view.zoom-fit" },
    // Zoom to fit everything on the canvas.
    .{ .name = "view.zoom-all" },
    // The selection (the context) fills the view; Centre: the workspace's
    // content centred at the zoom it has.
    .{ .name = "view.zoom-selection" },
    .{ .name = "view.centre" },
    // Per cent of actual size.
    .{ .name = "view.zoom-to", .param = .int },
    // Held: a drag pans, whatever is under it (a while-held mode).
    .{ .name = "view.pan-hold" },
    // Held: a drag zooms (up in, down out) about where it starts. Arg 0
    // (Z): tapped, the quick-zoom loupe on or off; held past 300 ms, the
    // loupe while held. Arg 1 (Shift+Z): tapped, a zoom step out.
    .{ .name = "view.zoom-hold", .param = .int },
    // How scrolling acts on the canvas: arg 0 automatic, 1 zooms, 2 pans.
    .{ .name = "view.scrolling", .param = .int },
    // What is being edited, legible, with as much around it as shows so.
    .{ .name = "view.frame-edit" },
    // The context brought into view: nothing if it is already inside the
    // view's margins, else the least pan (and only the zoom out needed) to
    // bring it there. The Browser does it on a choice. No key yet (the
    // owner, 2026-11-22).
    .{ .name = "view.reveal" },
    // The Browser opened down to the context and scrolled to it (its rows
    // never open by themselves: the owner, 2026-12-02).
    .{ .name = "browser.reveal" },
    // Every branch of the Browser closed but the part's worksheet, canvas
    // and frames.
    .{ .name = "browser.collapse" },
    // The Browser's keys: up (0), down (1), right: open or in (2), left:
    // close or out (3), first (4), last (5).
    .{ .name = "browser.move", .repeat = true, .param = .int },
    // The keyboard back to the canvas.
    .{ .name = "browser.leave" },
    .{ .name = "view.zoom-in", .repeat = true },
    .{ .name = "view.zoom-out", .repeat = true },
    // Drags snap to the grid, or not.
    .{ .name = "view.snap-grid" },
    // The rulers (a reading aid over the canvas and sketch views, near the
    // pointer): arg 1 shown, 0 hidden, -1 toggled.
    .{ .name = "view.rulers", .param = .int },
    // Drags snap to other objects' edges and centres and to construction
    // lines (smart guides), or not.
    .{ .name = "view.snap-objects" },
    // The active canvas in depth, or flat again (a plan's view: its 3D).
    .{ .name = "view.depth" },
    // A 3D viewport of the canvas beside the 2D one (or the 2D beside the
    // 3D), not in place.
    .{ .name = "view.depth-beside" },
    // A 3D view's cut plane: arg -1 the next (off, across x, across y,
    // level in z), 0 off, 1..3 square to x, y or z; its section shown flat
    // in an inset.
    .{ .name = "view.cut-plane", .param = .int },
    // "Project plane onto surface" (the owner, 2026-12-08), in a 3D view:
    // a sketch put on the tangent plane of the face clicked and projected
    // into the object from there.
    .{ .name = "view.project-plane" },
    .{ .name = "view.reference-plane" },
    // Part Design on the canvas: the chosen panel's outline padded (its
    // holes through), or a sketch on a face padded up from it.
    .{ .name = "tool.pad" },
    // A sketch on a face pocketed down into it: arg 0 by a depth, 1
    // through all.
    .{ .name = "tool.pocket", .param = .int },
    // Holes where clicked on a panel, or at the points of the sketch on a
    // face chosen.
    .{ .name = "tool.hole" },
    // Part Design: the chosen panel's top face's edges filleted (arg 0) or
    // chamfered (1).
    .{ .name = "tool.round-edges", .param = .int },
    // The canvas theme (canvas_theme.zig): arg its index, -1 the next one.
    .{ .name = "view.canvas-theme", .param = .int },
    // The fabrication checks (DRC) and the process's simulation, run on
    // the context's panel, else every panel with a process profile; shown
    // as result layers. Only ever run when asked.
    .{ .name = "fab.check" },

    .{ .name = "dialog.confirm" },
    .{ .name = "dialog.cancel" },
    // The card's width, device pixels.
    .{ .name = "dialog.calibrate-size.grow", .repeat = true, .param = .int },

    // A new part; the units' index: 0 mm, 1 inches.
    .{ .name = "start.new-part", .param = .int },
    .{ .name = "start.new-part-last" },
    // What a new part starts with.
    .{ .name = "part-start.canvas" },
    .{ .name = "part-start.sketch" },
    .{ .name = "part-start.sheet" },
    .{ .name = "part-start.text" },
    .{ .name = "start.open" },
    .{ .name = "start.display-correction" },
    // Which recent file, from 0.
    .{ .name = "start.open-recent", .param = .int },

    // By the grid's minor unit showing (`…-far`: its major unit).
    .{ .name = "canvas.object.nudge", .repeat = true, .param = .direction },
    .{ .name = "canvas.object.nudge-far", .repeat = true, .param = .direction },
    .{ .name = "canvas.object.delete" },
    .{ .name = "canvas.tile.edit-text" },
    .{ .name = "level.up" },
    .{ .name = "level.down" },
    .{ .name = "canvas.tool.cancel" },

    // Locks onto the nearest engagement point, then the next (1: back).
    .{ .name = "canvas.engage.lock", .repeat = true, .param = .int },
    .{ .name = "canvas.engage.release" },
    // 0 forward, 1 back.
    .{ .name = "canvas.selection.hunt", .repeat = true, .param = .int },
    .{ .name = "canvas.selection.clear" },
    .{ .name = "canvas.selection.nudge", .repeat = true, .param = .direction },
    .{ .name = "canvas.selection.nudge-far", .repeat = true, .param = .direction },
} ++ textActions() ++ [_]A{
    .{ .name = "text.select.all" },
    .{ .name = "text.edit.copy" },
    .{ .name = "text.edit.cut" },
    .{ .name = "text.edit.paste" },
    .{ .name = "text.edit.paste-plain" },
    .{ .name = "text.edit.paste-placed" },
    .{ .name = "text.edit.new-paragraph", .repeat = true },
    .{ .name = "text.edit.new-line", .repeat = true },
    .{ .name = "text.edit.transpose", .repeat = true },
    .{ .name = "text.edit.case-upper" },
    .{ .name = "text.edit.case-lower" },
    .{ .name = "text.edit.case-title" },
    // The whole displayed line (linenoise's Ctrl+U).
    .{ .name = "text.delete.line", .repeat = true },
    .{ .name = "text.style.bold" },
    .{ .name = "text.style.italic" },
    // A Native flow's other marks (the owner, 2026-12-15).
    .{ .name = "text.style.underline" },
    .{ .name = "text.style.strike" },
    .{ .name = "text.style.superscript" },
    .{ .name = "text.style.subscript" },
    // What the paragraph at the cursor is (Mnemopyx, 2026-12-17): a
    // heading of a level, or body text.
    .{ .name = "text.paragraph.heading-1" },
    .{ .name = "text.paragraph.heading-2" },
    .{ .name = "text.paragraph.heading-3" },
    .{ .name = "text.paragraph.body" },
    // Tables in flows (Mnemopyx, 2026-12-17): one put in at the cursor;
    // rows and columns at the caret's cell; the caret's moves in a table.
    .{ .name = "text.insert-table" },
    .{ .name = "text.table.add-row" },
    .{ .name = "text.table.add-column" },
    .{ .name = "text.table.remove-row" },
    .{ .name = "text.table.remove-column" },
    .{ .name = "text.table.leave" },
    // 0 forward, 1 back.
    .{ .name = "text.table.next-cell", .repeat = true, .param = .int },
    .{ .name = "text.table.next-row", .repeat = true },
    .{ .name = "text.table.row-up", .repeat = true },
    .{ .name = "text.table.row-down", .repeat = true },
    .{ .name = "text.table.caret-left", .repeat = true },
    .{ .name = "text.table.caret-right", .repeat = true },
    .{ .name = "text.table.caret-start" },
    .{ .name = "text.table.caret-end" },
    .{ .name = "text.table.delete-back", .repeat = true },
    .{ .name = "text.table.delete-forward", .repeat = true },
    .{ .name = "canvas.flow.edit-equation" },
    // 0 forward, 1 back.
    .{ .name = "canvas.flow.tab", .repeat = true, .param = .int },
    .{ .name = "canvas.flow.choose-case" },
    .{ .name = "canvas.flow.case-picker.pick", .param = .int },
    .{ .name = "canvas.flow.case-picker.previous", .param = .int },
    .{ .name = "canvas.flow.case-picker.cancel" },
    .{ .name = "canvas.flow.case-picker.take" },
    .{ .name = "canvas.flow.case-picker.move", .repeat = true, .param = .int },
    .{ .name = "canvas.flow.case-picker.back", .repeat = true },
    .{ .name = "canvas.flow.leave" },

    .{ .name = "canvas.equation.leave" },
    .{ .name = "canvas.equation.tab", .repeat = true, .param = .int },
    .{ .name = "canvas.equation.caret.left", .repeat = true },
    .{ .name = "canvas.equation.caret.right", .repeat = true },
    .{ .name = "canvas.equation.caret.up", .repeat = true },
    .{ .name = "canvas.equation.caret.down", .repeat = true },
    .{ .name = "canvas.equation.caret.start", .repeat = true },
    .{ .name = "canvas.equation.caret.end", .repeat = true },
    .{ .name = "canvas.equation.select.left", .repeat = true },
    .{ .name = "canvas.equation.select.right", .repeat = true },
    .{ .name = "canvas.equation.select.start", .repeat = true },
    .{ .name = "canvas.equation.select.end", .repeat = true },
    .{ .name = "canvas.equation.select.all" },
    .{ .name = "canvas.equation.copy" },
    .{ .name = "canvas.equation.cut" },
    .{ .name = "canvas.equation.paste" },
    .{ .name = "canvas.equation.delete-back", .repeat = true },
    .{ .name = "canvas.equation.delete-forward", .repeat = true },
    .{ .name = "canvas.equation.choose" },
    .{ .name = "canvas.equation.head.next", .repeat = true, .param = .int },
    .{ .name = "canvas.equation.head.out" },
    .{ .name = "canvas.equation.head.release" },
    .{ .name = "canvas.equation.head.nudge", .repeat = true, .param = .direction },
    .{ .name = "canvas.equation.head.scale-up" },
    .{ .name = "canvas.equation.head.scale-down" },
    .{ .name = "canvas.equation.head.turn-left" },
    .{ .name = "canvas.equation.head.turn-right" },
    .{ .name = "canvas.equation.head.reset" },
    .{ .name = "canvas.equation.head.slot-index" },
    .{ .name = "canvas.equation.head.slot-upper" },
    .{ .name = "canvas.equation.head.slot-lower" },
    .{ .name = "canvas.equation.head.limits" },

    .{ .name = "expression-line.tab", .repeat = true, .param = .int },
    .{ .name = "expression-line.completion.previous", .repeat = true },
    .{ .name = "expression-line.completion.next", .repeat = true },
    .{ .name = "expression-line.completion.accept", .repeat = true },
    .{ .name = "expression-line.completion.dismiss" },
    .{ .name = "expression-line.run.leave" },

    .{ .name = "panel-edit.cancel" },
    .{ .name = "panel-edit.remove-tile" },

    .{ .name = "sketch.tab", .repeat = true, .param = .int },
    .{ .name = "sketch.cancel", .repeat = true },
    .{ .name = "sketch.finish", .repeat = true },
    .{ .name = "sketch.delete", .repeat = true },
    .{ .name = "sketch.select-all" },
    .{ .name = "sketch.constraint.coincident", .repeat = true },
    .{ .name = "sketch.constraint.horizontal", .repeat = true },
    .{ .name = "sketch.constraint.vertical", .repeat = true },
    .{ .name = "sketch.constraint.point-on", .repeat = true },
    .{ .name = "sketch.constraint.tangent", .repeat = true },
    .{ .name = "sketch.constraint.perpendicular", .repeat = true },
    .{ .name = "sketch.constraint.equal", .repeat = true },
    .{ .name = "sketch.constraint.distance", .repeat = true },
    .{ .name = "sketch.constraint.radius", .repeat = true },
    .{ .name = "sketch.constraint.angle", .repeat = true },
    .{ .name = "sketch.constraint.lock", .repeat = true },
    .{ .name = "sketch.constraint.parallel", .repeat = true },
    .{ .name = "sketch.constraint.symmetric", .repeat = true },
    .{ .name = "sketch.constraint.horizontal-vertical", .repeat = true },
    .{ .name = "sketch.constraint.distance-x", .repeat = true },
    .{ .name = "sketch.constraint.distance-y", .repeat = true },
    .{ .name = "sketch.constraint.diameter", .repeat = true },
    .{ .name = "sketch.constraint.radius-diameter", .repeat = true },
    .{ .name = "sketch.tool.next", .repeat = true },
    // The variant of the tool that is on, by its digit.
    .{ .name = "sketch.tool.variant", .param = .int },
    // The size, the turn and the count of what is being drawn.
    .{ .name = "drawing.adjust.size", .repeat = true, .param = .int },
    .{ .name = "drawing.adjust.turn", .repeat = true, .param = .int },
    .{ .name = "drawing.adjust.count", .repeat = true, .param = .int },
    // What the tool in use offers to be set to: taken.
    .{ .name = "drawing.suggestion.take" },
    .{ .name = "sketch.transform" },
    // Close up on where a tool wants an answer placed finely, and back.
    .{ .name = "sketch.magnify" },
    .{ .name = "sketch.ink", .repeat = true },
    .{ .name = "sketch.stroke-tool" },
    .{ .name = "sketch.fill-tool" },
    .{ .name = "sketch.fill", .repeat = true },
    .{ .name = "sketch.caption" },
    .{ .name = "sketch.connect" },
    .{ .name = "sketch.divide" },
    .{ .name = "sketch.summary.leave", .repeat = true },
    // The polygon tool's sides and the tessellate tool's tile (buttons of
    // their drops, and sequences' choices): the argument, the sides.
    .{ .name = "polygon.triangle", .param = .int },
    .{ .name = "polygon.square", .param = .int },
    .{ .name = "polygon.pentagon", .param = .int },
    .{ .name = "polygon.hexagon", .param = .int },
    .{ .name = "polygon.heptagon", .param = .int },
    .{ .name = "polygon.octagon", .param = .int },
    .{ .name = "tessellate.triangles", .param = .int },
    .{ .name = "tessellate.squares", .param = .int },
    .{ .name = "tessellate.hexagons", .param = .int },
    .{ .name = "sketch.summary.back", .repeat = true },

    // Two characters typed next stand for a third (digraphs.zig).
    .{ .name = "text.digraph" },
    .{ .name = "digraph.cancel" },
    .{ .name = "digraph.back" },
};

const left: i32 = @backingInt(Direction.left);
const right: i32 = @backingInt(Direction.right);
const up: i32 = @backingInt(Direction.up);
const down: i32 = @backingInt(Direction.down);

/// The four arrows, bound to `action` in `mode`.
fn arrows(comptime md: []const u8, comptime ac: []const u8) [4]B {
    return .{
        .{ .mode = md, .chord = "left", .action = ac, .arg = left },
        .{ .mode = md, .chord = "right", .action = ac, .arg = right },
        .{ .mode = md, .chord = "up", .action = ac, .arg = up },
        .{ .mode = md, .chord = "down", .action = ac, .arg = down },
    };
}

/// The four arrows with Shift, bound to `ac` in `md`.
fn shiftArrows(comptime md: []const u8, comptime ac: []const u8) [4]B {
    return .{
        .{ .mode = md, .chord = "shift+left", .action = ac, .arg = left },
        .{ .mode = md, .chord = "shift+right", .action = ac, .arg = right },
        .{ .mode = md, .chord = "shift+up", .action = ac, .arg = up },
        .{ .mode = md, .chord = "shift+down", .action = ac, .arg = down },
    };
}

/// Enter and the keypad's Enter.
fn enters(comptime md: []const u8, comptime ac: []const u8) [2]B {
    return .{
        .{ .mode = md, .chord = "enter", .action = ac },
        .{ .mode = md, .chord = "kp_enter", .action = ac },
    };
}

/// The motions of text (`layout.caret.Motion`, by its names), each with the
/// operators move and select; those that delete too.
const text_motions = [_][]const u8{
    "char-prev",  "char-next", "word-prev",      "word-next",      "line-start",      "line-end",
    "line-up",    "line-down", "paragraph-prev", "paragraph-next", "paragraph-start", "paragraph-end",
    "flow-start", "flow-end",  "style-prev",     "style-next",
};
const text_deletes = [_][]const u8{ "char-prev", "char-next", "word-prev", "word-next", "line-start", "line-end" };

/// Every text action that is an operator on a motion: `text.move.<motion>`,
/// `text.select.<motion>`, `text.delete.<motion>`.
fn textActions() [2 * text_motions.len + text_deletes.len]A {
    var out: [2 * text_motions.len + text_deletes.len]A = undefined;
    for (text_motions, 0..) |m, i| {
        out[2 * i] = .{ .name = "text.move." ++ m, .repeat = true };
        out[2 * i + 1] = .{ .name = "text.select." ++ m, .repeat = true };
    }
    for (text_deletes, 0..) |m, i| out[2 * text_motions.len + i] = .{ .name = "text.delete." ++ m, .repeat = true };
    return out;
}

/// A flow's caret movements, each from the toolkit's text-field binding
/// (so as the platform has them), with and without selecting.
fn flowMoves() [20]B {
    const pairs = [_][2][]const u8{
        .{ "char_left", "char-prev" },   .{ "char_right", "char-next" },  .{ "word_left", "word-prev" },
        .{ "word_right", "word-next" },  .{ "line_start", "line-start" }, .{ "line_end", "line-end" },
        .{ "text_start", "flow-start" }, .{ "text_end", "flow-end" },     .{ "char_up", "line-up" },
        .{ "char_down", "line-down" },
    };
    var out: [20]B = undefined;
    for (pairs, 0..) |p, i| {
        out[2 * i] = .{ .mode = "canvas.flow", .chord = "bind:" ++ p[0], .action = "text.move." ++ p[1] };
        out[2 * i + 1] = .{ .mode = "canvas.flow", .chord = "bind:" ++ p[0] ++ "_select", .action = "text.select." ++ p[1] };
    }
    return out;
}

pub const binds = [_]B{
    .{ .mode = "global", .chord = "primary+n", .action = "file.new" },
    .{ .mode = "global", .chord = "primary+shift+n", .action = "file.new-drawing" },
    .{ .mode = "global", .chord = "primary+shift+w", .action = "file.close-part" },
    .{ .mode = "global", .chord = "primary+tab", .action = "views.next", .arg = 0 },
    .{ .mode = "browser", .chord = "up", .action = "browser.move", .arg = 0 },
    .{ .mode = "browser", .chord = "down", .action = "browser.move", .arg = 1 },
    .{ .mode = "browser", .chord = "right", .action = "browser.move", .arg = 2 },
    .{ .mode = "browser", .chord = "left", .action = "browser.move", .arg = 3 },
    .{ .mode = "browser", .chord = "home", .action = "browser.move", .arg = 4 },
    .{ .mode = "browser", .chord = "end", .action = "browser.move", .arg = 5 },
    .{ .mode = "browser", .chord = "enter", .action = "browser.leave" },
    .{ .mode = "browser", .chord = "escape", .action = "browser.leave" },
    .{ .mode = "browser", .chord = "minus", .action = "browser.collapse" },
    // Reveal in Browser: the period, as Blender's Show Active.
    .{ .mode = "view", .chord = "period", .action = "browser.reveal" },
    .{ .mode = "sheet", .chord = "up", .action = "sheet.move", .arg = 0 },
    .{ .mode = "sheet", .chord = "down", .action = "sheet.move", .arg = 1 },
    .{ .mode = "sheet", .chord = "right", .action = "sheet.move", .arg = 2 },
    .{ .mode = "sheet", .chord = "left", .action = "sheet.move", .arg = 3 },
    .{ .mode = "sheet", .chord = "home", .action = "sheet.move", .arg = 4 },
    .{ .mode = "sheet", .chord = "primary+home", .action = "sheet.move", .arg = 5 },
    .{ .mode = "sheet", .chord = "primary+end", .action = "sheet.move", .arg = 6 },
    .{ .mode = "sheet", .chord = "page_up", .action = "sheet.move", .arg = 7 },
    .{ .mode = "sheet", .chord = "page_down", .action = "sheet.move", .arg = 8 },
    .{ .mode = "sheet", .chord = "enter", .action = "sheet.move", .arg = 9 },
    .{ .mode = "sheet", .chord = "shift+enter", .action = "sheet.move", .arg = 10 },
    .{ .mode = "sheet", .chord = "tab", .action = "sheet.move", .arg = 11 },
    .{ .mode = "sheet", .chord = "shift+tab", .action = "sheet.move", .arg = 12 },
    .{ .mode = "sheet", .chord = "primary+up", .action = "sheet.jump", .arg = 0 },
    .{ .mode = "sheet", .chord = "primary+down", .action = "sheet.jump", .arg = 1 },
    .{ .mode = "sheet", .chord = "primary+right", .action = "sheet.jump", .arg = 2 },
    .{ .mode = "sheet", .chord = "primary+left", .action = "sheet.jump", .arg = 3 },
    .{ .mode = "sheet", .chord = "shift+up", .action = "sheet.extend", .arg = 0 },
    .{ .mode = "sheet", .chord = "shift+down", .action = "sheet.extend", .arg = 1 },
    .{ .mode = "sheet", .chord = "shift+right", .action = "sheet.extend", .arg = 2 },
    .{ .mode = "sheet", .chord = "shift+left", .action = "sheet.extend", .arg = 3 },
    .{ .mode = "sheet", .chord = "primary+shift+up", .action = "sheet.extend", .arg = 4 },
    .{ .mode = "sheet", .chord = "primary+shift+down", .action = "sheet.extend", .arg = 5 },
    .{ .mode = "sheet", .chord = "primary+shift+right", .action = "sheet.extend", .arg = 6 },
    .{ .mode = "sheet", .chord = "primary+shift+left", .action = "sheet.extend", .arg = 7 },
    .{ .mode = "sheet", .chord = "shift+home", .action = "sheet.extend", .arg = 8 },
    .{ .mode = "sheet", .chord = "primary+m", .action = "sheet.merge", .arg = 0 },
    .{ .mode = "sheet", .chord = "primary+shift+m", .action = "sheet.merge", .arg = 1 },
    .{ .mode = "sheet", .chord = "escape", .action = "sheet.drag.cancel" },
    .{ .mode = "sheet", .chord = "f2", .action = "sheet.edit" },
    .{ .mode = "sheet", .chord = "delete", .action = "sheet.clear", .arg = 0 },
    .{ .mode = "sheet", .chord = "backspace", .action = "sheet.clear", .arg = 1 },
    .{ .mode = "sheet", .chord = "primary+c", .action = "sheet.copy" },
    .{ .mode = "sheet", .chord = "primary+x", .action = "sheet.cut" },
    .{ .mode = "sheet", .chord = "primary+v", .action = "sheet.paste" },
    .{ .mode = "sheet", .chord = "primary+d", .action = "sheet.fill", .arg = 0 },
    .{ .mode = "sheet", .chord = "primary+r", .action = "sheet.fill", .arg = 1 },
    .{ .mode = "sheet", .chord = "primary+a", .action = "sheet.select-all" },
    // Calc's: rows (whole columns chosen: columns) inserted, deleted.
    .{ .mode = "sheet", .chord = "primary+'+'", .action = "sheet.insert", .arg = 0 },
    .{ .mode = "sheet", .chord = "primary+kp_add", .action = "sheet.insert", .arg = 0 },
    .{ .mode = "sheet", .chord = "primary+'-'", .action = "sheet.delete", .arg = 0 },
    .{ .mode = "sheet", .chord = "primary+kp_subtract", .action = "sheet.delete", .arg = 0 },
    .{ .mode = "sheet.edit", .chord = "up", .action = "sheet.move", .arg = 0 },
    .{ .mode = "sheet.edit", .chord = "down", .action = "sheet.move", .arg = 1 },
    .{ .mode = "sheet.edit", .chord = "right", .action = "sheet.edit.arrow", .arg = 2 },
    .{ .mode = "sheet.edit", .chord = "left", .action = "sheet.edit.arrow", .arg = 3 },
    .{ .mode = "sheet.edit", .chord = "enter", .action = "sheet.move", .arg = 9 },
    .{ .mode = "sheet.edit", .chord = "shift+enter", .action = "sheet.move", .arg = 10 },
    .{ .mode = "sheet.edit", .chord = "tab", .action = "sheet.move", .arg = 11 },
    .{ .mode = "sheet.edit", .chord = "shift+tab", .action = "sheet.move", .arg = 12 },
    .{ .mode = "sheet.edit", .chord = "escape", .action = "sheet.edit.leave" },
    .{ .mode = "global", .chord = "primary+shift+tab", .action = "views.next", .arg = 1 },
    .{ .mode = "global", .chord = "primary+o", .action = "file.open" },
    .{ .mode = "global", .chord = "primary+t", .action = "views.add" },
    .{ .mode = "global", .chord = "primary+e", .action = "views.add" },
    .{ .mode = "global", .chord = "primary+w", .action = "views.close" },
    .{ .mode = "global", .chord = "primary+shift+backslash", .action = "views.split-across" },
    .{ .mode = "global", .chord = "primary+s", .action = "file.save" },
    .{ .mode = "global", .chord = "f12", .action = "tools.inspector" },
    .{ .mode = "global", .chord = "f1", .action = "help.guide" },
    .{ .mode = "global", .chord = "f3", .action = "tools.command-search" },
    // The keys that open a pop-up of what can be done, on every desktop.
    .{ .mode = "global", .chord = "shift+f10", .action = "ribbon.actions" },
    .{ .mode = "global", .chord = "menu", .action = "ribbon.actions" },
    .{ .mode = "global", .chord = "primary+shift+s", .action = "file.save-as" },
    .{ .mode = "global", .chord = "primary+z", .action = "edit.undo" },
    .{ .mode = "global", .chord = "primary+shift+z", .action = "edit.redo" },
    .{ .mode = "global", .chord = "primary+y", .action = "edit.redo", .os = .not_mac },

    // As illustration and publishing apps have them; and unchorded where
    // nothing takes typed text.
    .{ .mode = "view", .chord = "primary+zero", .action = "view.zoom-fit" },
    .{ .mode = "view", .chord = "primary+alt+zero", .action = "view.zoom-all" },
    .{ .mode = "view", .chord = "primary+one", .action = "view.zoom-to", .arg = 100 },
    .{ .mode = "view", .chord = "primary+two", .action = "view.zoom-to", .arg = 200 },
    // By symbol: whichever keys type + = and - on the layout in use (on
    // German, + has a key of its own and = is Shift+0).
    .{ .mode = "view", .chord = "primary+'+'", .action = "view.zoom-in" },
    .{ .mode = "view", .chord = "primary+'='", .action = "view.zoom-in" },
    .{ .mode = "view", .chord = "primary+kp_add", .action = "view.zoom-in" },
    .{ .mode = "view", .chord = "primary+'-'", .action = "view.zoom-out" },
    .{ .mode = "view", .chord = "primary+kp_subtract", .action = "view.zoom-out" },
    .{ .mode = "view", .chord = "space", .action = "view.pan-hold" },
    .{ .mode = "view", .chord = "z", .action = "view.zoom-hold", .arg = 0 },
    .{ .mode = "view", .chord = "shift+z", .action = "view.zoom-hold", .arg = 1 },
    .{ .mode = "view", .chord = "primary+nine", .action = "view.frame-edit" },
    .{ .mode = "view", .chord = "nine", .action = "view.frame-edit" },
    .{ .mode = "view", .chord = "zero", .action = "view.zoom-fit" },
    .{ .mode = "view", .chord = "shift+zero", .action = "view.zoom-selection" },
    .{ .mode = "view", .chord = "one", .action = "view.zoom-to", .arg = 100 },
    .{ .mode = "view", .chord = "two", .action = "view.zoom-to", .arg = 200 },
    .{ .mode = "view", .chord = "equal", .action = "view.zoom-in" },
    .{ .mode = "view", .chord = "shift+equal", .action = "view.zoom-in" },
    .{ .mode = "view", .chord = "kp_add", .action = "view.zoom-in" },
    .{ .mode = "view", .chord = "minus", .action = "view.zoom-out" },
    .{ .mode = "view", .chord = "kp_subtract", .action = "view.zoom-out" },
    // Inkscape's key for snapping.
    .{ .mode = "view", .chord = "char:%", .action = "view.snap-grid" },
    // The rulers on and off: ; (every letter is taken on the canvas or in
    // a sketch), and Ctrl+R as illustration apps have it.
    .{ .mode = "view", .chord = "semicolon", .action = "view.rulers", .arg = -1 },
    .{ .mode = "view", .chord = "primary+r", .action = "view.rulers", .arg = -1 },
    // U for ultraviolet: the next canvas theme (Light Table, Black Light Table).
    .{ .mode = "view", .chord = "u", .action = "view.canvas-theme", .arg = -1 },
    .{ .mode = "view", .chord = "three", .action = "view.depth" },
    .{ .mode = "view", .chord = "shift+three", .action = "view.depth-beside" },
    .{ .mode = "view", .chord = "four", .action = "view.cut-plane", .arg = -1 },
    .{ .mode = "view", .chord = "five", .action = "view.project-plane" },
    .{ .mode = "view", .chord = "six", .action = "view.reference-plane" },
    .{ .mode = "view", .chord = "c", .action = "fab.check" },
    // The views, a key each where nothing takes typed text: \ splits side
    // by side (Shift: stacked), Q closes, ` fills the window, ] and [ go
    // along the window's tabs, Shift (} and {) moves the tab to the next
    // window or the one before.
    .{ .mode = "view", .chord = "backslash", .action = "views.split-across" },
    .{ .mode = "view", .chord = "shift+backslash", .action = "views.split-down" },
    .{ .mode = "view", .chord = "q", .action = "views.close" },
    .{ .mode = "view", .chord = "grave", .action = "views.maximize" },
    .{ .mode = "view", .chord = "right_bracket", .action = "views.tab-next", .arg = 1 },
    .{ .mode = "view", .chord = "left_bracket", .action = "views.tab-next", .arg = -1 },
    .{ .mode = "view", .chord = "shift+right_bracket", .action = "views.move-tab", .arg = 0 },
    .{ .mode = "view", .chord = "shift+left_bracket", .action = "views.move-tab", .arg = 1 },
} ++ enters("dialog", "dialog.confirm") ++ [_]B{
    .{ .mode = "dialog", .chord = "escape", .action = "dialog.cancel" },
    // Vim's digraph key (RFC 1345's mnemonics), where text is typed.
    .{ .mode = "text-entry", .chord = "ctrl+k", .action = "text.digraph" },
    .{ .mode = "text-entry", .chord = "ctrl+shift+k", .action = "text.digraph" },
    .{ .mode = "digraph", .chord = "escape", .action = "digraph.cancel" },
    .{ .mode = "digraph", .chord = "backspace", .action = "digraph.back" },
    .{ .mode = "dialog.calibrate-size", .chord = "left", .action = "dialog.calibrate-size.grow", .arg = -1 },
    .{ .mode = "dialog.calibrate-size", .chord = "right", .action = "dialog.calibrate-size.grow", .arg = 1 },
    .{ .mode = "dialog.calibrate-size", .chord = "shift+left", .action = "dialog.calibrate-size.grow", .arg = -10 },
    .{ .mode = "dialog.calibrate-size", .chord = "shift+right", .action = "dialog.calibrate-size.grow", .arg = 10 },

    .{ .mode = "start", .chord = "m", .action = "start.new-part", .arg = 0 },
    .{ .mode = "start", .chord = "i", .action = "start.new-part", .arg = 1 },
    .{ .mode = "part-start", .chord = "c", .action = "part-start.canvas" },
    .{ .mode = "part-start", .chord = "s", .action = "part-start.sketch" },
    .{ .mode = "part-start", .chord = "w", .action = "part-start.sheet" },
    .{ .mode = "part-start", .chord = "t", .action = "part-start.text" },
    .{ .mode = "start", .chord = "o", .action = "start.open" },
    .{ .mode = "start", .chord = "d", .action = "start.display-correction" },
} ++ enters("start", "start.new-part-last") ++ recents() ++
    arrows("canvas", "canvas.object.nudge") ++ shiftArrows("canvas", "canvas.object.nudge-far") ++ [_]B{
    .{ .mode = "plan", .chord = "space", .action = "program.play" },
    .{ .mode = "plan", .chord = "comma", .action = "program.layer-back" },
    .{ .mode = "plan", .chord = "period", .action = "program.layer-on" },
    .{ .mode = "plan", .chord = "page_up", .action = "plan.step-back" },
    .{ .mode = "plan", .chord = "page_down", .action = "plan.step-on" },
    .{ .mode = "plan", .chord = "home", .action = "program.to-start" },
    .{ .mode = "plan", .chord = "end", .action = "program.to-end" },
    .{ .mode = "canvas", .chord = "delete", .action = "canvas.object.delete" },
    .{ .mode = "canvas", .chord = "primary+x", .action = "edit.cut" },
    .{ .mode = "canvas", .chord = "primary+c", .action = "edit.copy" },
    .{ .mode = "canvas", .chord = "primary+v", .action = "edit.paste" },
    .{ .mode = "canvas", .chord = "primary+d", .action = "edit.duplicate" },
    .{ .mode = "canvas", .chord = "primary+g", .action = "edit.group" },
    .{ .mode = "canvas", .chord = "primary+shift+g", .action = "edit.explode" },
    .{ .mode = "canvas", .chord = "primary+backslash", .action = "canvas.tile.edit-text" },
    // A level out and in: the keys < and > are on, Shift or not.
    .{ .mode = "canvas", .chord = "primary+comma", .action = "level.up" },
    .{ .mode = "canvas", .chord = "primary+shift+comma", .action = "level.up" },
    .{ .mode = "canvas", .chord = "primary+period", .action = "level.down" },
    .{ .mode = "canvas", .chord = "primary+shift+period", .action = "level.down" },
    .{ .mode = "canvas", .chord = "escape", .action = "canvas.tool.cancel" },
    // Select boundaries, on and off.
    .{ .mode = "canvas", .chord = "b", .action = "tool.select-boundaries" },
    // Construction line (a guide), on and off.
    .{ .mode = "canvas", .chord = "g", .action = "tool.construction-line" },
    // The ribbon's tools, a single key each (shown on their buttons).
    .{ .mode = "canvas", .chord = "p", .action = "tool.promote-to-panel" },
    .{ .mode = "canvas", .chord = "i", .action = "tool.insert-figure" },
    .{ .mode = "canvas", .chord = "r", .action = "tool.layout-column-of-rows" },
    .{ .mode = "canvas", .chord = "shift+r", .action = "tool.layout-row-of-columns" },
    .{ .mode = "canvas", .chord = "t", .action = "tool.layout-single-track" },
    .{ .mode = "canvas", .chord = "shift+t", .action = "tool.layout-single-column" },
    .{ .mode = "canvas", .chord = "s", .action = "tool.add-shape" },
    .{ .mode = "canvas", .chord = "a", .action = "tool.select-area" },
    .{ .mode = "canvas", .chord = "o", .action = "tool.transform" },
    .{ .mode = "canvas", .chord = "m", .action = "tool.transform-mode" },
    .{ .mode = "canvas", .chord = "n", .action = "tool.new-sketch" },
    .{ .mode = "canvas", .chord = "e", .action = "tool.pad" },
    .{ .mode = "canvas", .chord = "d", .action = "tool.pocket", .arg = 0 },
    .{ .mode = "canvas", .chord = "shift+d", .action = "tool.pocket", .arg = 1 },
    .{ .mode = "canvas", .chord = "h", .action = "tool.hole" },
    .{ .mode = "canvas", .chord = "shift+e", .action = "tool.round-edges", .arg = 0 },
    .{ .mode = "canvas", .chord = "shift+c", .action = "tool.round-edges", .arg = 1 },
    .{ .mode = "canvas", .chord = "k", .action = "tool.constrain" },
    .{ .mode = "canvas", .chord = "f", .action = "tool.fit-to-tiles" },
    .{ .mode = "canvas", .chord = "x", .action = "tool.add-array" },
    .{ .mode = "canvas", .chord = "l", .action = "ribbon.layers" },
    .{ .mode = "canvas", .chord = "y", .action = "ribbon.styles" },
    // A paged context's pages (none has pages yet).
    .{ .mode = "canvas", .chord = "page_up", .action = "views.page-prev", .arg = 0 },
    .{ .mode = "canvas", .chord = "page_down", .action = "views.page-next", .arg = 0 },
    .{ .mode = "canvas", .chord = "home", .action = "views.page-prev", .arg = 1 },
    .{ .mode = "canvas", .chord = "end", .action = "views.page-next", .arg = 1 },
} ++ arrows("canvas.selection", "canvas.selection.nudge") ++ shiftArrows("canvas.selection", "canvas.selection.nudge-far") ++ [_]B{
    .{ .mode = "canvas.engage", .chord = "tab", .action = "canvas.engage.lock", .arg = 0 },
    .{ .mode = "canvas.engage", .chord = "shift+tab", .action = "canvas.engage.lock", .arg = 1 },
    .{ .mode = "canvas.engage", .chord = "escape", .action = "canvas.engage.release" },
    .{ .mode = "canvas.selection", .chord = "tab", .action = "canvas.selection.hunt", .arg = 0 },
    .{ .mode = "canvas.constrain-menu", .chord = "h", .action = "constrain-menu.horizontal" },
    .{ .mode = "canvas.constrain-menu", .chord = "v", .action = "constrain-menu.vertical" },
    .{ .mode = "canvas.constrain-menu", .chord = "d", .action = "constrain-menu.distance" },
    .{ .mode = "canvas.constrain-menu", .chord = "escape", .action = "constrain-menu.close" },
    .{ .mode = "canvas.dimension", .chord = "l", .action = "constraint.lock" },
    .{ .mode = "canvas.constrain-objects", .chord = "w", .action = "constrain-objects.equal-width" },
    .{ .mode = "canvas.constrain-objects", .chord = "h", .action = "constrain-objects.equal-height" },
    .{ .mode = "canvas.constrain-objects", .chord = "g", .action = "constrain-objects.gap" },
    .{ .mode = "canvas.constrain-objects", .chord = "t", .action = "constrain-objects.top" },
    .{ .mode = "canvas.constrain-objects", .chord = "b", .action = "constrain-objects.bottom" },
    .{ .mode = "canvas.constrain-objects", .chord = "l", .action = "constrain-objects.left" },
    .{ .mode = "canvas.constrain-objects", .chord = "r", .action = "constrain-objects.right" },
    .{ .mode = "canvas.constrain-objects", .chord = "m", .action = "constrain-objects.measure" },
    .{ .mode = "canvas.constrain-objects", .chord = "escape", .action = "constrain-objects.close" },
    .{ .mode = "canvas.selection", .chord = "shift+tab", .action = "canvas.selection.hunt", .arg = 1 },
    .{ .mode = "canvas.selection", .chord = "escape", .action = "canvas.selection.clear" },
} ++ flowMoves() ++ [_]B{
    .{ .mode = "canvas.flow", .chord = "bind:copy", .action = "text.edit.copy" },
    // A Native flow's other marks: underline (Ctrl+U is linenoise's line
    // kill), strike (before Cut, whose binding takes Shift too), and the
    // scripts: P raised (power), B lowered (below); Ctrl+= is zoom and
    // Ctrl+. Ctrl+, levels, which word processors use for these.
    .{ .mode = "canvas.flow", .chord = "primary+shift+u", .action = "text.style.underline" },
    .{ .mode = "canvas.flow", .chord = "primary+shift+x", .action = "text.style.strike" },
    .{ .mode = "canvas.flow", .chord = "primary+shift+p", .action = "text.style.superscript" },
    .{ .mode = "canvas.flow", .chord = "primary+shift+b", .action = "text.style.subscript" },
    // Headings as word processors key them; again on a heading of that
    // level: body text.
    .{ .mode = "canvas.flow", .chord = "primary+alt+one", .action = "text.paragraph.heading-1" },
    .{ .mode = "canvas.flow", .chord = "primary+alt+two", .action = "text.paragraph.heading-2" },
    .{ .mode = "canvas.flow", .chord = "primary+alt+three", .action = "text.paragraph.heading-3" },
    .{ .mode = "canvas.flow", .chord = "primary+alt+t", .action = "text.insert-table" },
    .{ .mode = "canvas.flow.table", .chord = "escape", .action = "text.table.leave" },
    .{ .mode = "canvas.flow.table", .chord = "tab", .action = "text.table.next-cell", .arg = 0 },
    .{ .mode = "canvas.flow.table", .chord = "shift+tab", .action = "text.table.next-cell", .arg = 1 },
    .{ .mode = "canvas.flow.table", .chord = "enter", .action = "text.table.next-row" },
    .{ .mode = "canvas.flow.table", .chord = "kp_enter", .action = "text.table.next-row" },
    .{ .mode = "canvas.flow.table", .chord = "up", .action = "text.table.row-up" },
    .{ .mode = "canvas.flow.table", .chord = "down", .action = "text.table.row-down" },
    .{ .mode = "canvas.flow.table", .chord = "left", .action = "text.table.caret-left" },
    .{ .mode = "canvas.flow.table", .chord = "right", .action = "text.table.caret-right" },
    .{ .mode = "canvas.flow.table", .chord = "home", .action = "text.table.caret-start" },
    .{ .mode = "canvas.flow.table", .chord = "end", .action = "text.table.caret-end" },
    .{ .mode = "canvas.flow.table", .chord = "backspace", .action = "text.table.delete-back" },
    .{ .mode = "canvas.flow.table", .chord = "delete", .action = "text.table.delete-forward" },
    .{ .mode = "canvas.flow.table", .chord = "primary+alt+r", .action = "text.table.add-row" },
    .{ .mode = "canvas.flow.table", .chord = "primary+alt+c", .action = "text.table.add-column" },
    .{ .mode = "canvas.flow", .chord = "bind:cut", .action = "text.edit.cut" },
    .{ .mode = "canvas.flow", .chord = "bind:paste", .action = "text.edit.paste" },
    .{ .mode = "canvas.flow", .chord = "primary+shift+v", .action = "text.edit.paste-plain" },
    .{ .mode = "canvas.flow", .chord = "primary+alt+v", .action = "text.edit.paste-placed" },
    // Ctrl+A is linenoise's line start in text (Travis, 2026-11-24): select
    // all is Cmd+A on a Mac, Ctrl+Shift+A elsewhere.
    .{ .mode = "canvas.flow", .chord = "bind:select_all", .action = "text.select.all", .os = .mac },
    .{ .mode = "canvas.flow", .chord = "ctrl+shift+a", .action = "text.select.all", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "primary+backslash", .action = "canvas.flow.edit-equation" },
    .{ .mode = "canvas.flow", .chord = "tab", .action = "canvas.flow.tab", .arg = 0 },
    .{ .mode = "canvas.flow", .chord = "shift+tab", .action = "canvas.flow.tab", .arg = 1 },
    .{ .mode = "canvas.flow", .chord = "enter", .action = "text.edit.new-paragraph" },
    .{ .mode = "canvas.flow", .chord = "kp_enter", .action = "text.edit.new-paragraph" },
    .{ .mode = "canvas.flow", .chord = "shift+enter", .action = "text.edit.new-line" },
    .{ .mode = "canvas.flow", .chord = "shift+kp_enter", .action = "text.edit.new-line" },
    .{ .mode = "canvas.flow", .chord = "backspace", .action = "text.delete.char-prev" },
    // Words, and to the line's start or end: Ctrl (Alt and Cmd on a Mac).
    .{ .mode = "canvas.flow", .chord = "ctrl+backspace", .action = "text.delete.word-prev", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "ctrl+delete", .action = "text.delete.word-next", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "ctrl+shift+backspace", .action = "text.delete.line-start", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "ctrl+shift+delete", .action = "text.delete.line-end", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "alt+backspace", .action = "text.delete.word-prev", .os = .mac },
    .{ .mode = "canvas.flow", .chord = "alt+delete", .action = "text.delete.word-next", .os = .mac },
    .{ .mode = "canvas.flow", .chord = "cmd+backspace", .action = "text.delete.line-start", .os = .mac },
    .{ .mode = "canvas.flow", .chord = "cmd+delete", .action = "text.delete.line-end", .os = .mac },
    // Paragraphs: Ctrl+Up and Down (Alt on a Mac); a change of character
    // style: Alt+Left and Right (Ctrl+Alt on a Mac). Shift selects.
    .{ .mode = "canvas.flow", .chord = "ctrl+up", .action = "text.move.paragraph-prev", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "ctrl+down", .action = "text.move.paragraph-next", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "ctrl+shift+up", .action = "text.select.paragraph-prev", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "ctrl+shift+down", .action = "text.select.paragraph-next", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "alt+up", .action = "text.move.paragraph-prev", .os = .mac },
    .{ .mode = "canvas.flow", .chord = "alt+down", .action = "text.move.paragraph-next", .os = .mac },
    .{ .mode = "canvas.flow", .chord = "alt+shift+up", .action = "text.select.paragraph-prev", .os = .mac },
    .{ .mode = "canvas.flow", .chord = "alt+shift+down", .action = "text.select.paragraph-next", .os = .mac },
    .{ .mode = "canvas.flow", .chord = "alt+left", .action = "text.move.style-prev", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "alt+right", .action = "text.move.style-next", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "alt+shift+left", .action = "text.select.style-prev", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "alt+shift+right", .action = "text.select.style-next", .os = .not_mac },
    .{ .mode = "canvas.flow", .chord = "ctrl+alt+left", .action = "text.move.style-prev", .os = .mac },
    .{ .mode = "canvas.flow", .chord = "ctrl+alt+right", .action = "text.move.style-next", .os = .mac },
    .{ .mode = "canvas.flow", .chord = "ctrl+alt+shift+left", .action = "text.select.style-prev", .os = .mac },
    .{ .mode = "canvas.flow", .chord = "ctrl+alt+shift+right", .action = "text.select.style-next", .os = .mac },
    // Bold and italic on the selection, or for what is typed next (Ctrl+B
    // was linenoise's character back: the Left arrow does that).
    .{ .mode = "canvas.flow", .chord = "primary+b", .action = "text.style.bold" },
    .{ .mode = "canvas.flow", .chord = "primary+i", .action = "text.style.italic" },
    .{ .mode = "canvas.flow", .chord = "delete", .action = "text.delete.char-next" },
    .{ .mode = "canvas.flow", .chord = "escape", .action = "canvas.flow.leave" },
    // linenoise's (readline's) keys, with Ctrl on every system; in text
    // they win over Graven's own (Travis, 2026-11-24): new file, new and
    // closed views work outside text, and the digraph key is Ctrl+Shift+K.
    .{ .mode = "canvas.flow", .chord = "ctrl+a", .action = "text.move.line-start" },
    .{ .mode = "canvas.flow", .chord = "ctrl+e", .action = "text.move.line-end" },
    .{ .mode = "canvas.flow", .chord = "ctrl+n", .action = "text.move.line-down" },
    .{ .mode = "canvas.flow", .chord = "ctrl+k", .action = "text.delete.line-end" },
    .{ .mode = "canvas.flow", .chord = "ctrl+t", .action = "text.edit.transpose" },
    // Cases of sorts: Ctrl+Space, then type part of a name, a digit (by
    // position: the number row's keys, whatever the layout types there) for a
    // row (0: the first), Enter for the highlighted one, Space for the case
    // before, or Esc.
    .{ .mode = "canvas.flow", .chord = "ctrl+space", .action = "canvas.flow.choose-case" },
    .{ .mode = "canvas.flow.case-picker", .chord = "ctrl+space", .action = "canvas.flow.case-picker.previous" },
    .{ .mode = "canvas.flow.case-picker", .chord = "char: ", .action = "canvas.flow.case-picker.previous", .arg = 1 },
    .{ .mode = "canvas.flow.case-picker", .chord = "enter", .action = "canvas.flow.case-picker.take" },
    .{ .mode = "canvas.flow.case-picker", .chord = "kp_enter", .action = "canvas.flow.case-picker.take" },
    .{ .mode = "canvas.flow.case-picker", .chord = "up", .action = "canvas.flow.case-picker.move", .arg = -1 },
    .{ .mode = "canvas.flow.case-picker", .chord = "down", .action = "canvas.flow.case-picker.move", .arg = 1 },
    .{ .mode = "canvas.flow.case-picker", .chord = "backspace", .action = "canvas.flow.case-picker.back" },
    .{ .mode = "canvas.flow.case-picker", .chord = "escape", .action = "canvas.flow.case-picker.cancel" },
    .{ .mode = "canvas.flow.case-picker", .chord = "@E10", .action = "canvas.flow.case-picker.pick", .arg = 0 },
    .{ .mode = "canvas.flow.case-picker", .chord = "@E01", .action = "canvas.flow.case-picker.pick", .arg = 1 },
    .{ .mode = "canvas.flow.case-picker", .chord = "@E02", .action = "canvas.flow.case-picker.pick", .arg = 2 },
    .{ .mode = "canvas.flow.case-picker", .chord = "@E03", .action = "canvas.flow.case-picker.pick", .arg = 3 },
    .{ .mode = "canvas.flow.case-picker", .chord = "@E04", .action = "canvas.flow.case-picker.pick", .arg = 4 },
    .{ .mode = "canvas.flow.case-picker", .chord = "@E05", .action = "canvas.flow.case-picker.pick", .arg = 5 },
    .{ .mode = "canvas.flow.case-picker", .chord = "@E06", .action = "canvas.flow.case-picker.pick", .arg = 6 },
    .{ .mode = "canvas.flow.case-picker", .chord = "@E07", .action = "canvas.flow.case-picker.pick", .arg = 7 },
    .{ .mode = "canvas.flow.case-picker", .chord = "@E08", .action = "canvas.flow.case-picker.pick", .arg = 8 },
    .{ .mode = "canvas.flow.case-picker", .chord = "@E09", .action = "canvas.flow.case-picker.pick", .arg = 9 },
    .{ .mode = "canvas.flow", .chord = "ctrl+w", .action = "text.delete.word-prev" },
    .{ .mode = "canvas.flow", .chord = "ctrl+f", .action = "text.move.char-next" },
    .{ .mode = "canvas.flow", .chord = "ctrl+p", .action = "text.move.line-up" },
    .{ .mode = "canvas.flow", .chord = "ctrl+d", .action = "text.delete.char-next" },
    .{ .mode = "canvas.flow", .chord = "ctrl+h", .action = "text.delete.char-prev" },
    .{ .mode = "canvas.flow", .chord = "ctrl+u", .action = "text.delete.line" },

    .{ .mode = "canvas.equation", .chord = "primary+backslash", .action = "canvas.equation.leave" },
    .{ .mode = "canvas.equation", .chord = "escape", .action = "canvas.equation.leave" },
} ++ enters("canvas.equation", "canvas.equation.leave") ++ [_]B{
    .{ .mode = "canvas.equation", .chord = "tab", .action = "canvas.equation.tab", .arg = 0 },
    .{ .mode = "canvas.equation", .chord = "shift+tab", .action = "canvas.equation.tab", .arg = 1 },
    .{ .mode = "canvas.equation", .chord = "up", .action = "canvas.equation.caret.up" },
    .{ .mode = "canvas.equation", .chord = "down", .action = "canvas.equation.caret.down" },
    .{ .mode = "canvas.equation", .chord = "left", .action = "canvas.equation.caret.left" },
    .{ .mode = "canvas.equation", .chord = "right", .action = "canvas.equation.caret.right" },
    .{ .mode = "canvas.equation", .chord = "home", .action = "canvas.equation.caret.start" },
    .{ .mode = "canvas.equation", .chord = "end", .action = "canvas.equation.caret.end" },
    .{ .mode = "canvas.equation", .chord = "shift+left", .action = "canvas.equation.select.left" },
    .{ .mode = "canvas.equation", .chord = "shift+right", .action = "canvas.equation.select.right" },
    .{ .mode = "canvas.equation", .chord = "shift+home", .action = "canvas.equation.select.start" },
    .{ .mode = "canvas.equation", .chord = "shift+end", .action = "canvas.equation.select.end" },
    .{ .mode = "canvas.equation", .chord = "bind:copy", .action = "canvas.equation.copy" },
    .{ .mode = "canvas.equation", .chord = "bind:cut", .action = "canvas.equation.cut" },
    .{ .mode = "canvas.equation", .chord = "bind:paste", .action = "canvas.equation.paste" },
    .{ .mode = "canvas.equation", .chord = "bind:select_all", .action = "canvas.equation.select.all", .os = .mac },
    .{ .mode = "canvas.equation", .chord = "ctrl+shift+a", .action = "canvas.equation.select.all", .os = .not_mac },
    .{ .mode = "canvas.equation", .chord = "backspace", .action = "canvas.equation.delete-back" },
    .{ .mode = "canvas.equation", .chord = "delete", .action = "canvas.equation.delete-forward" },
} ++ arrows("canvas.equation.head", "canvas.equation.head.nudge") ++ [_]B{
    .{ .mode = "canvas.equation.head", .chord = "tab", .action = "canvas.equation.head.next", .arg = 0 },
    .{ .mode = "canvas.equation.head", .chord = "shift+tab", .action = "canvas.equation.head.next", .arg = 1 },
    .{ .mode = "canvas.equation.head", .chord = "char:o", .action = "canvas.equation.head.out" },
    .{ .mode = "canvas.equation.head", .chord = "escape", .action = "canvas.equation.head.release" },
    .{ .mode = "canvas.equation.head", .chord = "char:=", .action = "canvas.equation.head.scale-up" },
    .{ .mode = "canvas.equation.head", .chord = "char:+", .action = "canvas.equation.head.scale-up" },
    .{ .mode = "canvas.equation.head", .chord = "char:-", .action = "canvas.equation.head.scale-down" },
    .{ .mode = "canvas.equation.head", .chord = "char:[", .action = "canvas.equation.head.turn-left" },
    .{ .mode = "canvas.equation.head", .chord = "char:]", .action = "canvas.equation.head.turn-right" },
    .{ .mode = "canvas.equation.head", .chord = "char:0", .action = "canvas.equation.head.reset" },
    .{ .mode = "canvas.equation.head", .chord = "char:i", .action = "canvas.equation.head.slot-index" },
    .{ .mode = "canvas.equation.head", .chord = "char:u", .action = "canvas.equation.head.slot-upper" },
    .{ .mode = "canvas.equation.head", .chord = "char:b", .action = "canvas.equation.head.slot-lower" },
    .{ .mode = "canvas.equation.head", .chord = "char:l", .action = "canvas.equation.head.limits" },

    .{ .mode = "expression-line", .chord = "tab", .action = "expression-line.tab", .arg = 0 },
    .{ .mode = "expression-line", .chord = "shift+tab", .action = "expression-line.tab", .arg = 1 },
    .{ .mode = "expression-line.completion", .chord = "up", .action = "expression-line.completion.previous" },
    .{ .mode = "expression-line.completion", .chord = "down", .action = "expression-line.completion.next" },
    .{ .mode = "expression-line.completion", .chord = "tab", .action = "expression-line.completion.accept" },
    .{ .mode = "expression-line.completion", .chord = "escape", .action = "expression-line.completion.dismiss" },
} ++ enters("expression-line.completion", "expression-line.completion.accept") ++ enters("expression-line.run", "expression-line.run.leave") ++ [_]B{
    .{ .mode = "expression-line.run", .chord = "escape", .action = "expression-line.run.leave" },
    .{ .mode = "expression-line.run", .chord = "primary+backslash", .action = "expression-line.run.leave" },

    .{ .mode = "panel-edit", .chord = "escape", .action = "panel-edit.cancel" },
    .{ .mode = "panel-edit", .chord = "delete", .action = "panel-edit.remove-tile" },
    .{ .mode = "panel-edit", .chord = "backspace", .action = "panel-edit.remove-tile" },

    .{ .mode = "sketch", .chord = "tab", .action = "sketch.tab", .arg = 0 },
    .{ .mode = "sketch", .chord = "shift+tab", .action = "sketch.tab", .arg = 1 },
    // While the values box shows, Tab is its (Mnemopyx 2026-12-22): the
    // pointer's lock is on Ctrl+Tab then.
    .{ .mode = "sketch", .chord = "ctrl+tab", .action = "sketch.tab", .arg = 0 },
    .{ .mode = "sketch", .chord = "ctrl+shift+tab", .action = "sketch.tab", .arg = 1 },
    .{ .mode = "sketch", .chord = "escape", .action = "sketch.cancel" },
} ++ enters("sketch", "sketch.finish") ++ [_]B{
    // The geometry tools all start with G (`geometry_sequences`; Mnemopyx,
    // 2026-12-25); a digit chooses the variant of the tool that is on: a
    // circle's 3 points, a polygon's sides. Select is Escape, as in FreeCAD.
    .{ .mode = "sketch", .chord = "zero", .action = "sketch.tool.variant", .arg = 0 },
    .{ .mode = "sketch", .chord = "one", .action = "sketch.tool.variant", .arg = 1 },
    .{ .mode = "sketch", .chord = "two", .action = "sketch.tool.variant", .arg = 2 },
    .{ .mode = "sketch", .chord = "three", .action = "sketch.tool.variant", .arg = 3 },
    .{ .mode = "sketch", .chord = "four", .action = "sketch.tool.variant", .arg = 4 },
    .{ .mode = "sketch", .chord = "five", .action = "sketch.tool.variant", .arg = 5 },
    .{ .mode = "sketch", .chord = "six", .action = "sketch.tool.variant", .arg = 6 },
    .{ .mode = "sketch", .chord = "seven", .action = "sketch.tool.variant", .arg = 7 },
    .{ .mode = "sketch", .chord = "eight", .action = "sketch.tool.variant", .arg = 8 },
    .{ .mode = "sketch", .chord = "nine", .action = "sketch.tool.variant", .arg = 9 },
    .{ .mode = "sketch", .chord = "primary+a", .action = "sketch.select-all" },
    .{ .mode = "sketch", .chord = "primary+x", .action = "edit.cut" },
    .{ .mode = "sketch", .chord = "primary+c", .action = "edit.copy" },
    .{ .mode = "sketch", .chord = "primary+v", .action = "edit.paste" },
    .{ .mode = "sketch", .chord = "primary+d", .action = "edit.duplicate" },
    .{ .mode = "sketch", .chord = "primary+g", .action = "edit.group" },
    .{ .mode = "sketch", .chord = "primary+shift+g", .action = "edit.explode" },
    .{ .mode = "sketch", .chord = "delete", .action = "sketch.delete" },
    .{ .mode = "sketch", .chord = "backspace", .action = "sketch.delete" },
    .{ .mode = "sketch", .chord = "m", .action = "sketch.tool.next" },
    // The Transform tool in a sketch (O is point-on here): Q; M then
    // switches rotate, skew and scale.
    // While drawing (Mnemopyx, 2026-12-29): + and - its size, [ and ] how
    // many, < and > turned; Alt, finer. Not drawing, they are the view's
    // (zoom, tabs). With Shift or without: + and = are one key.
    .{ .mode = "drawing", .chord = "s", .action = "drawing.suggestion.take" },
    .{ .mode = "drawing", .chord = "'+'", .action = "drawing.adjust.size", .arg = 1 },
    .{ .mode = "drawing", .chord = "'-'", .action = "drawing.adjust.size", .arg = -1 },
    .{ .mode = "drawing", .chord = "']'", .action = "drawing.adjust.count", .arg = 1 },
    .{ .mode = "drawing", .chord = "'['", .action = "drawing.adjust.count", .arg = -1 },
    .{ .mode = "drawing", .chord = "'>'", .action = "drawing.adjust.turn", .arg = 1 },
    .{ .mode = "drawing", .chord = "'<'", .action = "drawing.adjust.turn", .arg = -1 },
    .{ .mode = "drawing", .chord = "equal", .action = "drawing.adjust.size", .arg = 1 },
    .{ .mode = "drawing", .chord = "shift+equal", .action = "drawing.adjust.size", .arg = 1 },
    .{ .mode = "drawing", .chord = "kp_add", .action = "drawing.adjust.size", .arg = 1 },
    .{ .mode = "drawing", .chord = "minus", .action = "drawing.adjust.size", .arg = -1 },
    .{ .mode = "drawing", .chord = "kp_subtract", .action = "drawing.adjust.size", .arg = -1 },
    .{ .mode = "drawing", .chord = "alt+equal", .action = "drawing.adjust.size", .arg = 2 },
    .{ .mode = "drawing", .chord = "alt+shift+equal", .action = "drawing.adjust.size", .arg = 2 },
    .{ .mode = "drawing", .chord = "alt+kp_add", .action = "drawing.adjust.size", .arg = 2 },
    .{ .mode = "drawing", .chord = "alt+minus", .action = "drawing.adjust.size", .arg = -2 },
    .{ .mode = "drawing", .chord = "alt+kp_subtract", .action = "drawing.adjust.size", .arg = -2 },
    .{ .mode = "drawing", .chord = "right_bracket", .action = "drawing.adjust.count", .arg = 1 },
    .{ .mode = "drawing", .chord = "left_bracket", .action = "drawing.adjust.count", .arg = -1 },
    .{ .mode = "drawing", .chord = "period", .action = "drawing.adjust.turn", .arg = 1 },
    .{ .mode = "drawing", .chord = "shift+period", .action = "drawing.adjust.turn", .arg = 1 },
    .{ .mode = "drawing", .chord = "comma", .action = "drawing.adjust.turn", .arg = -1 },
    .{ .mode = "drawing", .chord = "shift+comma", .action = "drawing.adjust.turn", .arg = -1 },
    .{ .mode = "drawing", .chord = "alt+period", .action = "drawing.adjust.turn", .arg = 2 },
    .{ .mode = "drawing", .chord = "alt+shift+period", .action = "drawing.adjust.turn", .arg = 2 },
    .{ .mode = "drawing", .chord = "alt+comma", .action = "drawing.adjust.turn", .arg = -2 },
    .{ .mode = "drawing", .chord = "alt+shift+comma", .action = "drawing.adjust.turn", .arg = -2 },
    .{ .mode = "sketch", .chord = "q", .action = "sketch.transform" },
    .{ .mode = "sketch", .chord = "slash", .action = "sketch.magnify" },
    .{ .mode = "sketch", .chord = "u", .action = "sketch.end.update" },
    .{ .mode = "sketch", .chord = "x", .action = "sketch.end.discard" },
    .{ .mode = "sketch", .chord = "w", .action = "sketch.show.ink-only" },
    .{ .mode = "sketch", .chord = "f", .action = "sketch.fill" },
    // The stroke tool, S being FreeCAD's symmetric (Mnemopyx told, 2026-12-28).
    .{ .mode = "sketch", .chord = "shift+s", .action = "sketch.stroke-tool" },
    // Filled with tiles.
    .{ .mode = "sketch", .chord = "shift+f", .action = "sketch.tool.*", .arg = @backingInt(SkTool.tessellate) },
    // Add caption: B (N is FreeCAD's perpendicular).
    .{ .mode = "sketch", .chord = "b", .action = "sketch.caption" },
    .{ .mode = "sketch", .chord = "j", .action = "sketch.connect" },
    // Divide path (the owner, 2026-11-30): equal parts marked along it.
    .{ .mode = "sketch", .chord = "y", .action = "sketch.divide" },
} ++ constraint_keys ++ geometry_sequences ++ enters("sketch.summary", "sketch.summary.leave") ++ [_]B{
    .{ .mode = "sketch.summary", .chord = "escape", .action = "sketch.summary.back" },
};

/// The sketch's constraint keys, FreeCAD's Sketcher defaults (the owner,
/// 2026-12-03): single keys for the common ones, K then a key for the
/// rest (FreeCAD's K D, K R, K L …).
const constraint_keys = [_]B{
    .{ .mode = "sketch", .chord = "c", .action = "sketch.constraint.coincident" },
    .{ .mode = "sketch", .chord = "o", .action = "sketch.constraint.point-on" },
    .{ .mode = "sketch", .chord = "h", .action = "sketch.constraint.horizontal" },
    .{ .mode = "sketch", .chord = "v", .action = "sketch.constraint.vertical" },
    .{ .mode = "sketch", .chord = "a", .action = "sketch.constraint.horizontal-vertical" },
    .{ .mode = "sketch", .chord = "p", .action = "sketch.constraint.parallel" },
    .{ .mode = "sketch", .chord = "n", .action = "sketch.constraint.perpendicular" },
    .{ .mode = "sketch", .chord = "t", .action = "sketch.constraint.tangent" },
    .{ .mode = "sketch", .chord = "e", .action = "sketch.constraint.equal" },
    .{ .mode = "sketch", .chord = "s", .action = "sketch.constraint.symmetric" },
    // D: FreeCAD's Dimension, the one the selection suits (a distance,
    // across a circle its diameter).
    .{ .mode = "sketch", .chord = "d", .action = "sketch.constraint.distance" },
    .{ .mode = "sketch", .chord = "l", .action = "sketch.constraint.distance-x" },
    .{ .mode = "sketch", .chord = "i", .action = "sketch.constraint.distance-y" },
    .{ .mode = "sketch", .chord = "r", .action = "sketch.constraint.radius-diameter" },
    .{ .mode = "sketch", .chord = "k d", .action = "sketch.constraint.distance" },
    .{ .mode = "sketch", .chord = "k r", .action = "sketch.constraint.radius" },
    .{ .mode = "sketch", .chord = "k o", .action = "sketch.constraint.diameter" },
    .{ .mode = "sketch", .chord = "k s", .action = "sketch.constraint.radius-diameter" },
    .{ .mode = "sketch", .chord = "k a", .action = "sketch.constraint.angle" },
    .{ .mode = "sketch", .chord = "k l", .action = "sketch.constraint.lock" },
};

/// Every geometry tool of the sketch, under G (Mnemopyx, 2026-12-25: "Make
/// all geometry tools start with G, adopting FreeCAD keys"). A tool FreeCAD
/// has too is on its letters (checked against its CommandCreateGeo.cpp);
/// ours are on letters FreeCAD's tools of the kind leave free. G alone
/// chooses nothing: half a second on, every tool pulls down under its
/// button (`sketch/pulldowns.zig`). The keys that name a tool choose it and
/// end the sequence, so the next key is the tool's own (C joins its first
/// point); its other variants are then a digit (`sketch.tool.variant`).
const geometry_sequences = [_]B{
    .{ .mode = "sketch", .chord = "g y", .action = "sketch.tool.*", .arg = @backingInt(SkTool.point) },
    .{ .mode = "sketch", .chord = "g l", .action = "sketch.tool.*", .arg = @backingInt(SkTool.segment) },
    .{ .mode = "sketch", .chord = "g m", .action = "sketch.tool.*", .arg = @backingInt(SkTool.polyline) },
    .{ .mode = "sketch", .chord = "g a", .action = "sketch.tool.*", .arg = @backingInt(SkTool.arc_centre) },
    .{ .mode = "sketch", .chord = "g three a", .action = "sketch.tool.*", .arg = @backingInt(SkTool.arc_3pt) },
    .{ .mode = "sketch", .chord = "g e a", .action = "sketch.tool.*", .arg = @backingInt(SkTool.ellipse_arc) },
    .{ .mode = "sketch", .chord = "g c", .action = "sketch.tool.*", .arg = @backingInt(SkTool.circle) },
    .{ .mode = "sketch", .chord = "g three c", .action = "sketch.tool.*", .arg = @backingInt(SkTool.circle_3pt) },
    .{ .mode = "sketch", .chord = "g e e", .action = "sketch.tool.*", .arg = @backingInt(SkTool.ellipse_centre) },
    .{ .mode = "sketch", .chord = "g three e", .action = "sketch.tool.*", .arg = @backingInt(SkTool.ellipse_axis) },
    .{ .mode = "sketch", .chord = "g r", .action = "sketch.tool.*", .arg = @backingInt(SkTool.rect_corners) },
    .{ .mode = "sketch", .chord = "g v", .action = "sketch.tool.*", .arg = @backingInt(SkTool.rect_centre) },
    .{ .mode = "sketch", .chord = "g o", .action = "sketch.tool.*", .arg = @backingInt(SkTool.round_rect_corners) },
    .{ .mode = "sketch", .chord = "g p r", .action = "sketch.tool.*", .arg = @backingInt(SkTool.polygon) },
    .{ .mode = "sketch", .chord = "g p three", .action = "polygon.triangle", .arg = 3 },
    .{ .mode = "sketch", .chord = "g p four", .action = "polygon.square", .arg = 4 },
    .{ .mode = "sketch", .chord = "g p five", .action = "polygon.pentagon", .arg = 5 },
    .{ .mode = "sketch", .chord = "g p six", .action = "polygon.hexagon", .arg = 6 },
    .{ .mode = "sketch", .chord = "g p seven", .action = "polygon.heptagon", .arg = 7 },
    .{ .mode = "sketch", .chord = "g p eight", .action = "polygon.octagon", .arg = 8 },
    .{ .mode = "sketch", .chord = "g s", .action = "sketch.tool.*", .arg = @backingInt(SkTool.slot) },
    .{ .mode = "sketch", .chord = "g f f", .action = "sketch.tool.*", .arg = @backingInt(SkTool.fillet) },
    .{ .mode = "sketch", .chord = "g f c", .action = "sketch.tool.*", .arg = @backingInt(SkTool.chamfer) },
    .{ .mode = "sketch", .chord = "g t", .action = "sketch.tool.*", .arg = @backingInt(SkTool.trim) },
    .{ .mode = "sketch", .chord = "g q", .action = "sketch.tool.*", .arg = @backingInt(SkTool.extend) },
    .{ .mode = "sketch", .chord = "g z", .action = "sketch.tool.*", .arg = @backingInt(SkTool.split) },
    // Construction, as FreeCAD's G N.
    .{ .mode = "sketch", .chord = "g n", .action = "sketch.palette.construction" },
    // Ours: a Bézier curve (FreeCAD's letter for its splines), a dial,
    // an array, linked copies, text. (Tessellate fills a closed outline: it
    // is beside Fill, on Shift+F; Mnemopyx, 2026-12-25.)
    .{ .mode = "sketch", .chord = "g b", .action = "sketch.tool.*", .arg = @backingInt(SkTool.bezier) },
    .{ .mode = "sketch", .chord = "g d", .action = "sketch.tool.*", .arg = @backingInt(SkTool.dial) },
    .{ .mode = "sketch", .chord = "g k", .action = "sketch.tool.*", .arg = @backingInt(SkTool.polar_grid) },
    .{ .mode = "sketch", .chord = "g j", .action = "sketch.tool.*", .arg = @backingInt(SkTool.mirror) },
    .{ .mode = "sketch", .chord = "g g", .action = "sketch.tool.*", .arg = @backingInt(SkTool.guide) },
    .{ .mode = "sketch", .chord = "g u", .action = "sketch.tool.*", .arg = @backingInt(SkTool.text) },
    // Parallels made as you draw, switched on or off ("while").
    .{ .mode = "sketch", .chord = "g w", .action = "sketch.tool.*", .arg = @backingInt(SkTool.draw_offset) },
};

/// 1 to 9: the recent files on the start screen.
fn recents() [9]B {
    const keys = [_][]const u8{ "one", "two", "three", "four", "five", "six", "seven", "eight", "nine" };
    var out: [9]B = undefined;
    for (keys, 0..) |k, i| out[i] = .{ .mode = "start", .chord = k, .action = "start.open-recent", .arg = @intCast(i) };
    return out;
}

/// The hand-written actions, then every button's (elements.zig) that is
/// not among them: a button is a virtual key for its action.
const all_action_defs = blk: {
    @setEvalBranchQuota(10_000_000);
    var out: []const A = &action_defs;
    for (elements.button_actions) |name| {
        for (action_defs) |d| {
            if (std.mem.eql(u8, d.name, name)) break;
        } else out = out ++ [_]A{.{
            .name = name,
            // A list's button (`*`) stands for one of its items: a key
            // bound to it says which.
            .param = if (std.mem.indexOfScalar(u8, name, '*') != null) .int else .none,
        }};
    }
    const fixed = out[0..out.len].*;
    break :blk fixed;
};

pub const R = actions.Registry(dvui.enums.Key, platform.is_macos, &modes, &all_action_defs, &binds);

pub const ActionId = R.ActionId;
pub const ModeId = R.ModeId;

/// The action named `name` (checked when built).
/// Whether action `a`'s name is `prefix` or under it.
pub fn actionUnder(a: ActionId, prefix: []const u8) bool {
    return actions.under(R.actionName(a), prefix);
}

pub fn act(comptime name: []const u8) ActionId {
    return comptime R.action(name);
}

/// The mode named `name` (checked when built).
pub fn mode(comptime name: []const u8) ModeId {
    return comptime R.mode(name);
}

/// An action as a key asked for it.
pub const Invocation = struct {
    action: ActionId,
    arg: i32,
    /// By a key with Ctrl, Alt or Cmd (not one that types).
    chorded: bool = true,

    pub fn dir(inv: Invocation) Direction {
        return @fromBackingInt(@intCast(inv.arg));
    }
};

// The modes active now -------------------------------------------------------

var stack_buf: [8]ModeId = undefined;
var stack_len: usize = 0;

/// Sets the modes active now, outermost first (the GUI works it out from
/// its state each frame).
pub fn setStack(s: []const ModeId) void {
    stack_len = @min(s.len, stack_buf.len);
    @memcpy(stack_buf[0..stack_len], s[0..stack_len]);
    // A choice lasts only while its mode does.
    if (choice) |c| if (std.mem.indexOfScalar(ModeId, s, c.mode) == null) {
        choice = null;
    };
}

pub fn stack() []const ModeId {
    return stack_buf[0..stack_len];
}

/// Whether a mode inside `m` in the stack takes typed text: then `m`'s
/// unchorded printable keys type instead.
fn maskedByText(m: ModeId) bool {
    const s = stack();
    const at = std.mem.indexOfScalar(ModeId, s, m) orelse return false;
    for (s[at + 1 ..]) |inner| if (R.modeDef(inner).takes_text) return true;
    return false;
}

pub fn printable(k: dvui.enums.Key) bool {
    const i = @backingInt(k);
    return (i >= @backingInt(dvui.enums.Key.a) and i <= @backingInt(dvui.enums.Key.nine)) or
        (i >= @backingInt(dvui.enums.Key.space) and i <= @backingInt(dvui.enums.Key.grave)) or
        (i >= @backingInt(dvui.enums.Key.kp_divide) and i <= @backingInt(dvui.enums.Key.kp_equal));
}

/// The modifiers of key event `k`, or held now: a modifier pressed before
/// the window had the keyboard (or reported only as a change, as Wayland
/// may) is missing from the event, and SDL keeps the live state.
fn modsOf(k: dvui.Event.Key) actions.Mods {
    var m: actions.Mods = .{ .ctrl = k.mod.control(), .shift = k.mod.shift(), .alt = k.mod.alt(), .cmd = k.mod.command() };
    if (dvui.backend.kind == .sdl3) {
        const c = dvui.backend.c;
        const live = c.SDL_GetModState();
        if (live & c.SDL_KMOD_CTRL != 0) m.ctrl = true;
        if (live & c.SDL_KMOD_GUI != 0) m.cmd = true;
    }
    return m;
}

// The keyboard: positions and the layout in use --------------------------

/// What each key types on the layout in use (US English until the system
/// says; under the testing backend, always). Bindings by symbol and cases
/// of sorts resolve keys through it.
pub var layout: kb.Layout = kb.us;
var layout_stale = true;
var watching = false;

/// Each key event's SDL scancode, as SDL queued it: taken off in order as
/// the same events reach DVUI (`assignScancodes`), which carry no
/// scancode of their own.
const Queued = struct { hid: u16, key: i32 };
var queued: [64]Queued = undefined;
var queued_head: usize = 0;
var queued_len: usize = 0;

/// DVUI's key events this frame, by event number (numbered afresh each
/// frame), with the position each came from.
const Placed = struct { num: u16, pos: ?kb.Position };
var placed: [64]Placed = undefined;
var placed_len: usize = 0;

fn watch(_: ?*anyopaque, ev: [*c]dvui.backend.c.SDL_Event) callconv(.c) bool {
    const c = dvui.backend.c;
    const e = ev.*;
    switch (e.type) {
        c.SDL_EVENT_KEYMAP_CHANGED => layout_stale = true,
        c.SDL_EVENT_KEY_DOWN, c.SDL_EVENT_KEY_UP => {
            if (queued_len == queued.len) {
                queued_head = (queued_head + 1) % queued.len;
                queued_len -= 1;
            }
            queued[(queued_head + queued_len) % queued.len] = .{ .hid = @intCast(e.key.scancode), .key = @intCast(e.key.key) };
            queued_len += 1;
        },
        else => {},
    }
    return true;
}

/// At the start of a frame: watches SDL's events (once), reads the layout
/// again if it changed, and gives this frame's key events their positions.
pub fn beginFrame() void {
    frame_no +%= 1;
    // A click (anywhere) leaves a choice open.
    if (choice != null) for (dvui.events()) |*e| switch (e.evt) {
        .mouse => |me| if (me.action == .press and !(if (choice_view) |v| v.holds(me.p) else false) and !(if (choice_button) |r| r.contains(me.p) else false)) {
            choice = null;
        },
        else => {},
    };
    if (dvui.backend.kind != .sdl3) return;
    const c = dvui.backend.c;
    if (!watching) {
        watching = c.SDL_AddEventWatch(watch, null);
    }
    if (layout_stale) {
        layout_stale = false;
        readLayout();
    }
    assignScancodes();
}

/// The layout from SDL: what each position types, without and with Shift.
fn readLayout() void {
    const c = dvui.backend.c;
    var l: kb.Layout = .{};
    for (kb.grid, 0..) |g, i| {
        l.lower[i] = symOf(c.SDL_GetKeyFromScancode(g.hid, c.SDL_KMOD_NONE, false));
        l.upper[i] = symOf(c.SDL_GetKeyFromScancode(g.hid, c.SDL_KMOD_SHIFT, false));
    }
    layout = l;
    if (log) {
        std.debug.print("keys: layout", .{});
        for (kb.grid, 0..) |g, i| std.debug.print(" {s}={s}{s}", .{ &g.pos.name(), layout.lower[i].slice(), layout.upper[i].slice() });
        std.debug.print("\n", .{});
    }
}

fn symOf(key: u32) kb.Sym {
    const c = dvui.backend.c;
    if (key & c.SDLK_SCANCODE_MASK != 0 or key < 0x20 or key == 0x7f or key > 0x10ffff) return .{};
    return .ofCodepoint(@intCast(key));
}

fn assignScancodes() void {
    placed_len = 0;
    for (dvui.events()) |*e| {
        const k = switch (e.evt) {
            .key => |k| k,
            else => continue,
        };
        // The next queued key event that DVUI makes this key of (others,
        // for another window, are dropped).
        var pos: ?kb.Position = null;
        while (queued_len > 0) {
            const q = queued[queued_head];
            queued_head = (queued_head + 1) % queued.len;
            queued_len -= 1;
            if (dvui.backend.SDL_keysym_to_dvui(q.key) == k.code) {
                pos = kb.atHid(q.hid);
                break;
            }
        }
        if (placed_len == placed.len) continue;
        placed[placed_len] = .{ .num = e.num, .pos = pos };
        placed_len += 1;
    }
}

fn placedAt(num: u16) ?*Placed {
    for (placed[0..placed_len]) |*p| if (p.num == num) return p;
    return null;
}

/// Where key event `e` came from on the keyboard: from SDL's scancode, or
/// (under the testing backend, or when it is not known) the US position
/// of its key.
pub fn positionOf(e: *const dvui.Event, k: dvui.Event.Key) ?kb.Position {
    if (placedAt(e.num)) |p| if (p.pos) |pos| return pos;
    return usPosition(k.code);
}

fn usPosition(code: dvui.enums.Key) ?kb.Position {
    const name: []const u8 = switch (code) {
        .zero => "0",
        .one => "1",
        .two => "2",
        .three => "3",
        .four => "4",
        .five => "5",
        .six => "6",
        .seven => "7",
        .eight => "8",
        .nine => "9",
        .equal => "=",
        .minus => "-",
        .left_bracket => "[",
        .right_bracket => "]",
        .backslash => "\\",
        .semicolon => ";",
        .apostrophe => "'",
        .comma => ",",
        .period => ".",
        .slash => "/",
        .grave => "`",
        .space => " ",
        else => blk: {
            const t = @tagName(code);
            break :blk if (t.len == 1) t else return null;
        },
    };
    return (kb.us.find(name) orelse return null).pos;
}

/// Whether key event `e` (modifiers `mods`) is the key of `chord` by
/// position or symbol, with its modifiers.
fn hitsKey(e: *const dvui.Event, k: dvui.Event.Key, mods: actions.Mods, chord: R.KeyChord) bool {
    switch (chord.what) {
        .pos => |p| return chord.mods.eql(mods) and (positionOf(e, k) orelse return false).eql(p),
        .sym => |s| {
            const at = layout.find(s) orelse return false;
            var want = chord.mods;
            if (at.shift) want.shift = true;
            return want.eql(mods) and (positionOf(e, k) orelse return false).eql(at.pos);
        },
        else => return false,
    }
}

/// Whether key event `e` (modifiers `mods`) is `chord`'s key, in a mode
/// `masked` by one that takes typed text.
fn hits(e: *const dvui.Event, k: dvui.Event.Key, mods: actions.Mods, chord: R.KeyChord, masked: bool) bool {
    return switch (chord.what) {
        .code => |code| code == k.code and chord.mods.eql(mods) and
            !(masked and !chord.mods.chorded() and printable(code)),
        .pos, .sym => hitsKey(e, k, mods, chord) and
            !(masked and !chord.mods.chorded() and printable(k.code)),
        .bind => |name| k.matchBind(name),
        .char => false,
    };
}

fn invocation(b: R.Binding) Invocation {
    return .{ .action = b.action, .arg = b.arg, .chorded = switch (b.chord.what) {
        .code, .pos, .sym => b.chord.mods.chorded(),
        else => true,
    } };
}

/// The action event `e` asks for in `in` (innermost first): the first
/// binding that matches, in the first mode that has one. A key down, or a
/// repeat for an action that repeats; a typed character for a `char:`
/// binding. Null: none (the event is left alone). A key that starts or
/// goes on with a sequence is the sequence's (`Choice`).
pub fn match(e: *const dvui.Event, in: []const ModeId) ?Invocation {
    if (e.handled) return null;
    switch (e.evt) {
        .key => |k| {
            if (k.action == .up) return null;
            if (seqStep(e, k)) |step| return step.forModes(e, in);
            const mods = modsOf(k);
            for (in) |m| {
                const masked = maskedByText(m);
                // A key that starts a sequence here opens its choice
                // (whatever a plain binding of the same key would do).
                if (k.action == .down and !isModifier(k.code)) for (R.tables[m]) |b| {
                    if (b.prefix.len == 0 or !hits(e, k, mods, b.prefix[0], masked)) continue;
                    return remember(e, advance(m, &.{}, b.prefix[0])).forModes(e, in);
                };
                for (R.tables[m]) |b| {
                    if (b.prefix.len > 0) continue;
                    if (k.action == .repeat and !R.def(b.action).repeat) continue;
                    // Unfinished, outside developer mode: no key reaches it.
                    if (maturity.hidden(R.actionName(b.action))) continue;
                    if (hits(e, k, mods, b.chord, masked)) return logged(invocation(b), m);
                }
            }
            return null;
        },
        .text => |t| {
            // The character a key of a sequence typed: the sequence's.
            if (choice != null or seq_frame == frame_no) return null;
            const txt = switch (t.action) {
                .value => |v| v.txt,
                else => return null,
            };
            for (in) |m| {
                if (maskedByText(m)) continue;
                for (R.tables[m]) |b| if (!maturity.hidden(R.actionName(b.action))) switch (b.chord.what) {
                    .char => |ch| if (std.mem.eql(u8, ch, txt)) return logged(.{ .action = b.action, .arg = b.arg, .chorded = false }, m),
                    else => {},
                };
            }
            return null;
        },
        else => return null,
    }
}

// Sequences: a modal choice ---------------------------------------------------

/// The choice open now (a sequence's first keys typed, `g p`): in which
/// mode, and those keys. What it offers is read from the mode's bindings
/// that go on from them; nothing else is kept.
pub const Choice = struct {
    mode: ModeId,
    keys: [max_seq]R.KeyChord = undefined,
    len: usize = 0,
    /// When its first key was pressed (ms, `nowMs`): what it offers is
    /// shown only after a while, so keys typed at once show nothing.
    since: i64 = 0,

    pub fn typed(c: *const Choice) []const R.KeyChord {
        return c.keys[0..c.len];
    }
};
const max_seq = 6;
pub var choice: ?Choice = null;

/// What shows a choice's offers as things to click (the sketch's
/// pull-downs): whether a press at a place is its own (it does not leave
/// the choice), and the keys nothing is bound to (arrows, Enter).
pub var choice_view: ?struct { holds: *const fn (dvui.Point.Physical) bool, key: *const fn (dvui.enums.Key) void } = null;

/// Where the button standing for the open choice's first key was drawn last
/// (`first_keys.zig`): a press there is the button's, which leaves the
/// choice itself.
pub var choice_button: ?dvui.Rect.Physical = null;

/// A sequence's first key, in its mode: what the sequences of a group of
/// buttons share (the sketch's G).
pub const FirstKey = struct {
    mode: ModeId,
    key: R.KeyChord,

    pub fn eql(a: FirstKey, b: FirstKey) bool {
        return a.mode == b.mode and a.key.eql(b.key);
    }

    /// Whether it has been typed: the choice open began with it.
    pub fn open(f: FirstKey) bool {
        const c = choice orelse return false;
        return c.mode == f.mode and c.keys[0].eql(f.key);
    }

    /// Its choice opened as its key does (the action bound to the key
    /// alone, if any, is the caller's to run), or left when open.
    pub fn toggle(f: FirstKey) ?Invocation {
        if (f.open()) {
            leaveChoice();
            return null;
        }
        choice = null;
        return advance(f.mode, &.{}, f.key).inv;
    }
};

/// How long the choice open has been (ms), or null.
pub fn choiceAge() ?i64 {
    return if (choice) |c| nowMs() - c.since else null;
}

fn nowMs() i64 {
    return std.Io.Clock.awake.now(dvui.io).toMilliseconds();
}

/// Frames, counted, so an event is known again when asked about twice.
var frame_no: u64 = 0;
/// The frame in which a key last went to a sequence (its typed character
/// goes with it).
var seq_frame: u64 = std.math.maxInt(u64);

/// What a key did to a sequence: an action to run in a mode (a prefix's,
/// or the choice made), or nothing but the sequence's own step.
const Step = struct {
    inv: ?Invocation,
    mode: ModeId,

    fn forModes(st: Step, e: *const dvui.Event, in: []const ModeId) ?Invocation {
        if (st.inv) |inv| {
            if (maturity.hidden(R.actionName(inv.action))) return null;
            if (std.mem.indexOfScalar(ModeId, in, st.mode) != null) return inv;
            return null;
        }
        // A step with no action of its own: nobody else's key.
        @constCast(e).handled = true;
        return null;
    }
};

/// The last key event a sequence took, and what it made of it: asked about
/// again (by each place that takes keys), the same answer.
var seq_event: ?struct { frame: u64, num: u16, step: Step } = null;

fn isModifier(code: dvui.enums.Key) bool {
    return switch (code) {
        .left_shift, .right_shift, .left_control, .right_control, .left_alt, .right_alt, .left_command, .right_command, .caps_lock, .num_lock => true,
        else => false,
    };
}

/// Key event `e` for a sequence: one already taken, or a step of the open
/// choice. Null: not a sequence's (yet).
fn seqStep(e: *const dvui.Event, k: dvui.Event.Key) ?Step {
    if (seq_event) |se| if (se.frame == frame_no and se.num == e.num) return se.step;
    if (isModifier(k.code)) return null;
    const mods = modsOf(k);
    if (choice) |*c| {
        // A held key's repeats: nothing more.
        if (k.action == .repeat) return remember(e, .{ .inv = null, .mode = c.mode });
        const masked = maskedByText(c.mode);
        var next: ?R.KeyChord = null;
        for (R.tables[c.mode]) |b| if (b.goesOnFrom(c.typed()) and hits(e, k, mods, b.key(c.len), masked)) {
            next = b.key(c.len);
            break;
        };
        const n = next orelse {
            // Esc leaves the choice; so does a chorded key (Ctrl+Z), which
            // then does what it does anyway. Any other key nothing goes on
            // with does nothing: the choice waits (Mnemopyx, 2026-12-25).
            const m = c.mode;
            if (k.code == .escape or mods.chorded()) {
                choice = null;
                if (k.code != .escape) return null;
            } else if (choice_view) |v| v.key(k.code);
            return remember(e, .{ .inv = null, .mode = m });
        };
        return remember(e, advance(c.mode, c.typed(), n));
    }
    return null;
}

/// Keys `typed` in mode `m`, then `n`: the choice goes on (with the
/// action bound to the keys so far, if any) or is made.
fn advance(m: ModeId, typed: []const R.KeyChord, n: R.KeyChord) Step {
    var c: Choice = .{ .mode = m, .since = if (choice) |o| o.since else nowMs() };
    @memcpy(c.keys[0..typed.len], typed);
    c.keys[typed.len] = n;
    c.len = typed.len + 1;
    var exact: ?R.Binding = null;
    var more = false;
    for (R.tables[m]) |b| {
        if (b.isSeq(c.typed())) exact = exact orelse b;
        if (b.goesOnFrom(c.typed()) and b.len() <= max_seq) more = true;
    }
    choice = if (more) c else null;
    if (log) {
        std.debug.print("key: sequence", .{});
        for (c.typed()) |t| {
            var buf: [32]u8 = undefined;
            std.debug.print(" {s}", .{chordText(&buf, t) orelse "?"});
        }
        std.debug.print("{s}\n", .{if (more) " …" else ""});
    }
    return .{ .inv = if (exact) |b| logged(invocation(b), m) else null, .mode = m };
}

fn remember(e: *const dvui.Event, st: Step) Step {
    seq_event = .{ .frame = frame_no, .num = e.num, .step = st };
    seq_frame = frame_no;
    return st;
}

/// Leaves the choice open now, if any (a click elsewhere; Esc is matched
/// here already).
pub fn leaveChoice() void {
    choice = null;
}

/// With a choice open: the keys still to type for action `a` (argument
/// `arg`) in it, the next first, into `buf`, or null when it is not one
/// the choice offers. What the interface lights up.
pub fn choiceRest(buf: []u8, a: ActionId, arg: i32) ?[]const u8 {
    const c = choice orelse return null;
    var best: ?R.Binding = null;
    for (R.tables[c.mode]) |b| {
        if (b.action != a or b.arg != arg or !b.goesOnFrom(c.typed())) continue;
        if (best == null or b.len() < best.?.len()) best = b;
    }
    const b = best orelse return null;
    var w: std.Io.Writer = .fixed(buf);
    for (c.len..b.len()) |i| {
        var cb: [32]u8 = undefined;
        if (i > c.len) w.writeByte(' ') catch return null;
        w.writeAll(chordText(&cb, b.key(i)) orelse return null) catch return null;
    }
    return w.buffered();
}

/// Whether action `a` (argument `arg`) is the one the keys typed so far
/// ran: the choice's own key (G P's Polygon), lit as the mode shown.
pub fn choiceOwn(a: ActionId, arg: i32) bool {
    const c = choice orelse return false;
    for (R.tables[c.mode]) |b| if (b.action == a and b.arg == arg and b.isSeq(c.typed())) return true;
    return false;
}

/// The keys typed so far in the choice open now ("G P"), or null.
pub fn choiceTyped(buf: []u8) ?[]const u8 {
    const c = choice orelse return null;
    var w: std.Io.Writer = .fixed(buf);
    for (c.typed(), 0..) |t, i| {
        var cb: [32]u8 = undefined;
        if (i > 0) w.writeByte(' ') catch return null;
        w.writeAll(chordText(&cb, t) orelse "?") catch return null;
    }
    return w.buffered();
}

/// What the open choice offers, one per next key: that key, and the
/// binding a key goes to (the one it makes, else the shortest going on
/// from it), and whether more keys come after it.
pub const Offer = struct { key: R.KeyChord, binding: R.Binding, more: bool };
pub fn choiceOffers(out: []Offer) []Offer {
    const c = choice orelse return out[0..0];
    var n: usize = 0;
    for (R.tables[c.mode]) |b| {
        if (!b.goesOnFrom(c.typed())) continue;
        const nk = b.key(c.len);
        const at = for (out[0..n], 0..) |o, i| {
            if (o.key.eql(nk)) break i;
        } else null;
        if (at) |i| {
            if (b.len() == c.len + 1) out[i].binding = b else out[i].more = true;
            if (out[i].binding.len() > c.len + 1 and b.len() < out[i].binding.len()) out[i].binding = b;
            continue;
        }
        if (n == out.len) break;
        out[n] = .{ .key = nk, .binding = b, .more = b.len() > c.len + 1 };
        n += 1;
    }
    return out[0..n];
}

/// Whether a mode inside `m` in the stack binds event `e`: then the inner
/// mode's meaning wins (Ctrl+E is line end in text, a new view outside).
pub fn shadowed(e: *const dvui.Event, m: ModeId) bool {
    const s = stack();
    const at = std.mem.indexOfScalar(ModeId, s, m) orelse return false;
    var k = s.len;
    while (k > at + 1) {
        k -= 1;
        const was = log;
        log = false;
        defer log = was;
        if (match(e, s[k .. k + 1]) != null) return true;
    }
    return false;
}

/// Whether a mode in the stack that takes typed text, other than `m`, binds
/// event `e`: the text's own editor's keys win over a generic text mode's
/// (Ctrl+K kills to the line's end in a flow, starts a digraph elsewhere).
pub fn takenByEditor(e: *const dvui.Event, m: ModeId) bool {
    for (stack()) |o| {
        if (o == m or !R.modeDef(o).takes_text) continue;
        const was = log;
        log = false;
        defer log = was;
        if (match(e, &.{o}) != null) return true;
    }
    return false;
}

/// GRAVEN_KEY_LOG: each action a key asks for, printed with the modes
/// active.
pub var log = false;

fn logged(inv: Invocation, m: ModeId) Invocation {
    if (log) {
        std.debug.print("key: {s}({d}) in {s} [", .{ R.actionName(inv.action), inv.arg, R.modeName(m) });
        for (stack(), 0..) |s, i| std.debug.print("{s}{s}", .{ if (i > 0) " > " else "", R.modeName(s) });
        std.debug.print("]\n", .{});
    }
    return inv;
}

/// For a key released (event `e`): the action its key is bound to in mode
/// `m` (whatever the modifiers now), for actions held down (`view.pan-hold`).
pub fn released(e: *const dvui.Event, m: ModeId) ?ActionId {
    if (e.handled) return null;
    const k = switch (e.evt) {
        .key => |k| k,
        else => return null,
    };
    if (k.action != .up) return null;
    for (R.tables[m]) |b| if (b.prefix.len == 0) switch (b.chord.what) {
        .code => |code| if (code == k.code) return b.action,
        .pos => |p| if (positionOf(e, k)) |at| if (at.eql(p)) return b.action,
        .sym => |sym| if (layout.find(sym)) |f| if (positionOf(e, k)) |at| if (at.eql(f.pos)) return b.action,
        else => {},
    };
    return null;
}

/// `match` in one mode.
pub fn match1(e: *const dvui.Event, m: ModeId) ?Invocation {
    return match(e, &.{m});
}

// Shortcuts shown ---------------------------------------------------------

/// The key that does `a` (with argument `arg`) in mode `m`, as a menu
/// shows it ("Ctrl+Shift+S"): the first chorded binding, else the first;
/// null when none. `bind:` chords are the toolkit's and not shown.
pub fn shortcut(buf: []u8, m: ModeId, a: ActionId, arg: i32) ?[]const u8 {
    return shortcutPreferring(buf, m, a, arg, true);
}

/// As `shortcut`, preferring a chorded key (`chorded`: one that works
/// while a field has the keyboard, for menus) or a single key (for the
/// ribbon's keys, which show the single-key commands).
pub fn shortcutPreferring(buf: []u8, m: ModeId, a: ActionId, arg: i32, chorded: bool) ?[]const u8 {
    return shortcutBeside(buf, m, a, arg, chorded, null);
}

/// As `shortcutPreferring`, but no key that mode `over` takes first: it does
/// not do `a` there.
pub fn shortcutBeside(buf: []u8, m: ModeId, a: ActionId, arg: i32, chorded: bool, over: ?ModeId) ?[]const u8 {
    const b = bindingPreferring(m, a, arg, chorded, over) orelse return bindShortcut(buf, m, a, arg);
    var w: std.Io.Writer = .fixed(buf);
    for (0..b.len()) |i| {
        var cb: [32]u8 = undefined;
        if (i > 0) w.writeByte(' ') catch return null;
        w.writeAll(chordText(&cb, b.key(i)) orelse return null) catch return null;
    }
    return w.buffered();
}

/// The binding `shortcutPreferring` shows.
fn bindingPreferring(m: ModeId, a: ActionId, arg: i32, chorded: bool, over: ?ModeId) ?R.Binding {
    var best: ?R.Binding = null;
    for (R.tables[m]) |b| {
        if (b.action != a or b.arg != arg or b.chord.what == .bind) continue;
        if (over) |o| if (o != m and for (R.tables[o]) |x| {
            if (std.meta.eql(x.key(0), b.key(0))) break true;
        } else false) continue;
        const better = if (best) |o|
            (o.prefix.len > 0 and b.prefix.len == 0) or
                (o.prefix.len == b.prefix.len and o.chord.mods.chorded() != chorded and b.chord.mods.chorded() == chorded)
        else
            true;
        if (better) best = b;
    }
    return best;
}

/// The first key of the sequence a ribbon button for action `a` (`arg`)
/// shows, in the innermost active mode that binds it; null when its key
/// there is a single one.
pub fn firstKeyOf(a: ActionId, arg: i32) ?FirstKey {
    const st = stack();
    var i = st.len;
    while (i > 0) {
        i -= 1;
        const b = bindingPreferring(st[i], a, arg, false, null) orelse continue;
        return if (b.len() > 1) .{ .mode = st[i], .key = b.key(0) } else null;
    }
    return null;
}

/// Action `a`'s key when it is bound only through the toolkit's own
/// binding (`bind:copy`): that binding's keys as this system has them, so
/// menus show Cut, Copy and Paste's keys too (Mnemopyx, 2026-12-17).
fn bindShortcut(buf: []u8, m: ModeId, a: ActionId, arg: i32) ?[]const u8 {
    for (R.tables[m]) |b| {
        if (b.action != a or b.arg != arg or b.chord.what != .bind) continue;
        const tk = dvui.currentWindow().keybinds.get(b.chord.what.bind) orelse continue;
        const key = tk.key orelse continue;
        var w: std.Io.Writer = .fixed(buf);
        const kn = platform.key_names;
        if (tk.control orelse false) w.writeAll(kn.ctrl) catch return null;
        if (tk.command orelse false) w.writeAll(kn.cmd) catch return null;
        if (tk.alt orelse false) w.writeAll(kn.alt) catch return null;
        if (tk.shift orelse false) w.writeAll(kn.shift) catch return null;
        w.writeAll(keyName(key)) catch return null;
        return w.buffered();
    }
    return null;
}

/// One chord as shown ("Ctrl+Shift+S", "G").
pub fn chordText(buf: []u8, c: R.KeyChord) ?[]const u8 {
    var w: std.Io.Writer = .fixed(buf);
    const kn = platform.key_names;
    if (c.mods.ctrl) w.writeAll(kn.ctrl) catch return null;
    if (c.mods.cmd) w.writeAll(kn.cmd) catch return null;
    if (c.mods.alt) w.writeAll(kn.alt) catch return null;
    if (c.mods.shift) w.writeAll(kn.shift) catch return null;
    switch (c.what) {
        .char, .sym => |t| w.writeAll(t) catch return null,
        .code => |k| w.writeAll(keyName(k)) catch return null,
        .pos => |p| {
            // What the key types here, a letter as its capital.
            const t = layout.typed(p, false);
            if (t.len == 1 and std.ascii.isLower(t[0])) w.writeByte(std.ascii.toUpper(t[0])) catch return null else if (t.len > 0) w.writeAll(t) catch return null else w.writeAll(&p.name()) catch return null;
        },
        .bind => return null,
    }
    return w.buffered();
}

/// A key's name as shown.
pub fn keyName(k: dvui.enums.Key) []const u8 {
    return switch (k) {
        inline .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m, .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z => |c| comptime upper(@tagName(c)),
        .f1 => "F1",
        .f2 => "F2",
        .f3 => "F3",
        .f4 => "F4",
        .f5 => "F5",
        .f6 => "F6",
        .f7 => "F7",
        .f8 => "F8",
        .f9 => "F9",
        .f10 => "F10",
        .f11 => "F11",
        .f12 => "F12",
        .menu => "Menu",
        .zero => "0",
        .one => "1",
        .two => "2",
        .three => "3",
        .four => "4",
        .five => "5",
        .six => "6",
        .seven => "7",
        .eight => "8",
        .nine => "9",
        .equal => "=",
        .minus => "-",
        .left_bracket => "[",
        .right_bracket => "]",
        .backslash => "\\",
        .semicolon => ";",
        .apostrophe => "'",
        .comma => ",",
        .period => ".",
        .slash => "/",
        .grave => "`",
        .kp_add => "Num +",
        .kp_subtract => "Num -",
        .kp_enter => "Num Enter",
        .enter => "Enter",
        .escape => "Esc",
        .tab => "Tab",
        .space => "Space",
        .delete => "Del",
        .backspace => "Backspace",
        .end => "End",
        .page_up => "PgUp",
        .page_down => "PgDn",
        .left => "Left",
        .right => "Right",
        .up => "Up",
        .down => "Down",
        else => @tagName(k),
    };
}

fn upper(comptime s: []const u8) []const u8 {
    comptime {
        var out: [s.len]u8 = undefined;
        for (s, 0..) |c, i| out[i] = std.ascii.toUpper(c);
        const final = out;
        return &final;
    }
}
