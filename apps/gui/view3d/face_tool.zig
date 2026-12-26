//! The tools that ask for a face (`lib/tools/canvas`, a question of kind
//! `.face`), in a 3D view: the face under the pointer found and shown, and
//! a click on one given to the tool as its answer. What a tool does with it
//! is the kit's; what each shows before the click is with its own drawing
//! (`ref_planes.draw`, `project_tool.projPreview`).

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const tools = @import("graven_tools");
const redraw = @import("../redraw.zig");
const doc = @import("../doc.zig");
const canvas_run = @import("../canvas/run.zig");
const camera3d = @import("camera3d.zig");
const faces = @import("faces.zig");
const ref_planes = @import("ref_planes.zig");

/// The face under the pointer, and the view it is in.
var under: ?struct { view: u8, hit: faces.Hit } = null;

var press_at: ?dvui.Point.Physical = null;

/// Whether the tool chosen asks for a face.
pub fn on() bool {
    return switch (doc.state.tool) {
        .reference_plane, .project_plane => true,
        else => false,
    };
}

/// The face under the pointer in view `v`, with such a tool chosen.
pub fn hover(v: u8) ?faces.Hit {
    if (!on()) return null;
    const x = under orelse return null;
    return if (x.view == v) x.hit else null;
}

/// What such a tool may land on. The pointer shows what it is over even
/// where it cannot go: the tool says why when it is clicked.
fn filter() faces.Filter {
    return .{ .plane = doc.state.tool == .reference_plane };
}

/// A pointer event in view `v` (box `wd` over `area`, camera `cam`, space
/// `si`): a click, not a drag (which turns the view), is the answer. True
/// when it took the event.
pub fn event(e: *dvui.Event, wd: *dvui.WidgetData, v: u8, area: dvui.Rect.Physical, cam: camera3d.Cam3d, si: usize) bool {
    const me = e.evt.mouse;
    switch (me.action) {
        .position, .motion => if (!dvui.captured(wd.id)) {
            const s = faces.shownFor(si) orelse return false;
            const was = hover(v);
            under = if (faces.pick(s, area, cam, me.p, filter())) |h| .{ .view = v, .hit = h } else null;
            if (!std.meta.eql(was, hover(v))) redraw.ask();
        },
        .press => if (me.button == .left and dvui.eventMatchSimple(e, wd)) {
            press_at = me.p;
        },
        .release => if (me.button == .left) if (press_at) |pd| {
            press_at = null;
            if (@abs(me.p.x - pd.x) + @abs(me.p.y - pd.y) > 4 * dvui.windowNaturalScale()) return false;
            const s = faces.shownFor(si) orelse return false;
            const h = faces.pick(s, area, cam, me.p, filter()) orelse return false;
            if (dvui.captured(wd.id)) dvui.captureMouse(null, e.num);
            e.handle(@src(), wd);
            canvas_run.answerFace(.{ .x = h.p[0], .y = h.p[1] }, faceOf(si, h));
            under = null;
            return true;
        },
        else => {},
    }
    return false;
}

/// The face `h` touched, as an answer has it.
pub fn faceOf(si: usize, h: faces.Hit) tools.canvas.Face {
    if (doc.state.tool == .reference_plane) if (ref_planes.onReference(si, h.face)) |f| return f;
    return .{
        .of = switch (h.face.owner) {
            .generated => |id| .{ .generated = id },
            .reference => |r| .{ .reference = r.reference },
            else => .nothing,
        },
        .plane = ref_planes.planeOf(faces.planeAt(h.p, h.n)),
    };
}
