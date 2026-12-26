//! When the window is drawn again: one rule, kept in one place (Mnemopyx,
//! 2026-12-26: "Updates to model set the view frame to dirty and force a
//! redraw up to once per refresh").
//!
//! At the end of every frame Graven asks for one more, once, when in it
//!
//! - what the views draw from changed (`Shown`): the document, whatever
//!   changed it (an action, an undo, a tool's preview, a job's result), what
//!   is chosen in it, the tool, what is said, where the view looks;
//! - an action ran (`app.runAction`, `app.runButtonAction`);
//! - an event was taken (`Event.handle`), other than the pointer's place,
//!   which comes with every frame: what the event did may show in what was
//!   drawn before it;
//! - something asked (`ask`): state no event and no document tells of, a
//!   prompt put away, a view moved by the frame itself.
//!
//! So what changes the document, runs an action or handles an event asks
//! for nothing. A thing that moves by itself (an animation) sets DVUI's
//! timer; another thread wakes the window (`app.wakeGui`).

const std = @import("std");
const dvui = @import("dvui");
const app = @import("main.zig");

var asked = false;

/// What the views draw from, of what more than one of them shows.
pub const Shown = struct {
    /// The document open, and its state.
    document: u64,
    revision: u64,
    /// The active view, and where it looks: its middle and scale.
    view: u8,
    at: [3]f64,
    context: app.Context,
    tool: app.Tool,
    /// A hash of what the status line says.
    status: u64,
};

var drawn: ?Shown = null;

/// One more frame after this one.
pub fn ask() void {
    asked = true;
}

/// The end of a frame, `now` being what the next would draw from.
pub fn endFrame(now: Shown) void {
    const changed = !std.meta.eql(@as(?Shown, now), drawn);
    drawn = now;
    const took = for (dvui.events()) |*e| {
        if (e.handled and !(e.evt == .mouse and e.evt.mouse.action == .position)) break true;
    } else false;
    if (asked or changed or took) dvui.refresh(null, @src(), null);
    asked = false;
}
