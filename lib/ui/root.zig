//! The interface's own models (`graven_ui`): what the UI is made of, as
//! data, with no dependency on the GUI (Mnemopyx, 2026-12-15: MVC for UI
//! as well as for CAD elements; docs/source-layout.md). The GUI's views
//! read these and draw them; edits to them are their own functions here.
//!
//! First: tracks of tiles (`track.zig`), the ribbon read from a layout
//! file, and the live sequence a view's configuration is made in place
//! (`live.zig`). And the views of a document: its window's splits and
//! tabs, and what is done to them (`views.zig`).

pub const track = @import("track.zig");
pub const Layout = track.Layout;
pub const Tile = track.Tile;
pub const Track = track.Track;
pub const live = @import("live.zig");
pub const Live = live.Live;
pub const views = @import("views.zig");

test {
    _ = track;
    _ = live;
    _ = views;
}
