//! Control for "the active view changed" (Mnemopyx, 2026-12-15: controller
//! logic in files of its own, separate from views and grouped by action;
//! control for actions reaching several views grouped together).
//!
//! The active view names its ribbon configuration, and the one live
//! ribbon (`lib/ui` `Live`, drawn by ribbon_tiles.zig) is made that
//! configuration in place when it changes (2026-12-15: "a live
//! reconfiguration of the same underlying sequence and track
//! structure"). Its keys are looked up in the view's own context (a
//! sheet's, a plan's).

const app = @import("../main.zig");
const doc = @import("../doc.zig");
const ribbon_tiles = @import("../ribbon_tiles.zig");
const flow_view = @import("../flow/root.zig");

/// The ribbon configuration the active view shows (its name in the
/// layout's [view]); null for a view with no ribbon.
pub fn ribbonConfiguration() ?[]const u8 {
    return switch (app.activeKind()) {
        .sheet => "sheet",
        .manufacture => "plan",
        .extension, .settings => null,
        .canvas => if (doc.sketch_edit != null) "sketch" else if (flow_view.view.galleyShown()) "flow" else "canvas",
    };
}

/// The context the active view's ribbon keys are looked up in: a sheet's
/// or a plan's own, else the document's.
pub fn ribbonContext() @TypeOf(doc.state.context) {
    return switch (app.activeKind()) {
        .sheet => .{ .sheet = doc.sheet_sel.sheet },
        .manufacture => .{ .plan = @fromBackingInt(@intCast(app.vl.views[app.vl.active].target)) },
        else => doc.state.context,
    };
}

/// The thing selected, while the ribbon is drawn with the view's own
/// context in its place.
pub var selected: @TypeOf(doc.state.context) = .file;

/// The live ribbon made the active view's configuration, when the view
/// changed (nothing when it did not). Whether the view has a ribbon.
pub fn syncRibbon() bool {
    const name = ribbonConfiguration() orelse return false;
    ribbon_tiles.configure(name);
    return true;
}
