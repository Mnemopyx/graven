//! The settings space: the view and its sections' navigation (view), shared
//! row widgets (controls), General, Appearance and Developer (prefs), and
//! the extension manager (ext_manager), and the project's styles (styles). Other files reach it through these names.
pub const view_ = @import("view.zig");
pub const controls = @import("controls.zig");
pub const prefs = @import("prefs.zig");
pub const ext_manager = @import("ext_manager.zig");

pub const Section = view_.Section;
pub const show = view_.show;
pub const view = view_.view;
pub const handlers = view_.handlers ++ styles.handlers;
pub const styles = @import("styles.zig");
pub const autoLoadPos = ext_manager.autoLoadPos;
pub const setAutoLoad = ext_manager.setAutoLoad;
pub const installFrom = ext_manager.installFrom;
