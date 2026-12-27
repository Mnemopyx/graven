//! The sheet's side of the tool kit (`lib/tools/sheet`, docs/tools.md):
//! what a press on the grid takes hold of (what is typed in a cell:
//! `entry.zig`), the pointer and escape given to
//! the one `Session` as events, and what it makes shown, then given to the
//! document. Nothing here knows how any of it is made; a tool is a file in
//! `lib/tools/sheet`.
//!
//! What is under way is shown over the sheet as it is (`size`, `outline`),
//! in every view of it; only what is chosen follows as it goes, and goes
//! back when it is let go of.

const layout = @import("graven_layout");
const tools = @import("graven_tools");
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const off_thread = @import("../off_thread.zig");
const redraw = @import("../redraw.zig");
const edit = @import("edit.zig");
const entry = @import("entry.zig");
const select = @import("select.zig");
pub const kit = tools.sheet;
const ObjectId = layout.model.ObjectId;

/// How far a press may stray and still be a click, points.
const slack = 2.25;

var made: ?kit.Session = null;
/// The document and the sheet the session is about.
var about: u64 = 0;
var of: ObjectId = .none;
/// What was chosen before the press.
var was: @TypeOf(doc.sheet_sel) = .{};

/// At the end, before the host it works on.
pub fn deinit() void {
    if (made) |*s| s.deinit();
    made = null;
}

fn theSheet() ?*const kit.Sheet {
    const m = &doc.state.model;
    return m.sheets.items[m.sheetIndex(of) orelse return null];
}

fn view() ?kit.Session.View {
    const sh = theSheet() orelse return null;
    const sel = doc.sheet_sel;
    return .{ .of = sh, .rev = doc.state.model.revision, .conditions = .{ .options = .{
        .chosen = .{ .row = sel.row, .col = sel.col, .anchor = sel.anchor },
        .block = select.sheetBlock(sh) orelse return null,
    } } };
}

/// The session, while it is of a sheet that is there.
fn current() ?*kit.Session {
    const s = if (made) |*x| x else return null;
    if (s.run.tool == null) return null;
    if (about != doc.doc_generation or theSheet() == null or (s.run.tool.? == &kit.point and entry.in(of) == null)) {
        s.drop();
        return null;
    }
    return s;
}

/// A press on sheet `id` took hold of what `a` is on, for tool `t`;
/// `before`: what was chosen until then.
pub fn hold(id: ObjectId, t: *const kit.Tool, a: kit.Answer, before: @TypeOf(doc.sheet_sel)) void {
    if (made == null) made = .init(doc.state.gpa, off_thread.host());
    const s = &made.?;
    s.drop();
    about = doc.doc_generation;
    of = id;
    was = before;
    const v = view() orelse return;
    s.choose(t);
    if (s.answer(v, a) != null) s.choose(null);
}

/// The pointer is there, something being held.
pub fn aim(a: kit.Answer) void {
    const s = current() orelse return;
    s.aim(view() orelse return, a, slack);
    take(s);
}

/// The press let go of there.
pub fn release(a: kit.Answer) void {
    const s = current() orelse return;
    const t = s.run.tool.?;
    if (s.release(view() orelse return, a, slack)) |pressed| {
        // A click on the block's edge chooses the cell under it.
        if (t == &kit.move) doc.sheet_sel = .{ .sheet = of, .row = pressed.cell[0], .col = pressed.cell[1] };
        return;
    }
    take(s);
}

/// What was made, shown or given to the document.
fn take(s: *kit.Session) void {
    if (s.tick(view() orelse return)) |o| switch (o) {
        .refused => |why| app.tell(why),
        .made => |m| {
            var x = m;
            defer x.drop();
            var b: edit.SheetBlock = .{ .a = x.arena.allocator(), .edits = .fromOwnedSlice(@constCast(x.edits)) };
            if (edit.commitBlock(of, &b, null)) |_| {
                if (x.choose) |c| choose(x.tool, c);
            } else |_| app.tell("That change could not be made. ");
            if (view()) |v| s.handedOver(v) else s.drop();
        },
    } else if (s.shown) |x| if (x.tool.only_chooses) if (x.choose) |c| choose(x.tool, c);
    redraw.ask();
}

fn choose(t: *const kit.Tool, c: kit.Choice) void {
    if (t == &kit.point) {
        const to = c.anchor orelse .{ c.row, c.col };
        entry.point(.{ c.row, c.col }, to);
    } else doc.sheet_sel = .{ .sheet = of, .row = c.row, .col = c.col, .anchor = c.anchor };
}

/// Escape, or undo, with something held: whether there was.
pub fn letGo() bool {
    const s = current() orelse return false;
    if (s.run.tool.? == &kit.select) doc.sheet_sel = was;
    _ = s.escape(.cancel);
    redraw.ask();
    return true;
}

/// The tool holding something of sheet `id`.
pub fn held(id: ObjectId) ?*const kit.Tool {
    const s = current() orelse return null;
    return if (of == id) s.run.tool else null;
}

/// How wide a column of sheet `id`, or how high a row, is being made.
pub fn size(id: ObjectId) ?kit.Size {
    _ = held(id) orelse return null;
    return (made.?.shown orelse return null).size;
}

/// The block of sheet `id` that what is held goes to, or will fill.
pub fn outline(id: ObjectId) ?kit.Block {
    _ = held(id) orelse return null;
    return (made.?.shown orelse return null).outline;
}
