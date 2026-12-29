//! What a canvas tool makes with: the document's own actions, done in a
//! copy of it and written down as they are done.

const std = @import("std");
const layout = @import("graven_layout");
const canvas = @import("root.zig");
const job = @import("job.zig");
const history = layout.history;

pub const Maker = struct {
    /// The copy, with everything made so far.
    doc: *canvas.Model,
    /// The actions done in it, one step.
    done: *history.History,
    /// Holds what is made, as long as it is wanted.
    a: std.mem.Allocator,
    options: job.Options,
    /// What was chosen when the tool was used.
    chosen: []const canvas.ObjectId,
    /// How many answers there are; the rest are stood in for.
    n: usize,
    /// This is the result, not a preview.
    final: bool,
    /// The tool it is, and the job it runs in.
    tool: *const canvas.Tool,
    task: ?*job.Task = null,
    /// Whether to stop: asked by loops.
    stop: job.Stop = null,

    /// What is chosen after.
    choose: job.Choice = .nothing,
    /// A constraint whose value is to be asked for.
    ask: ?job.Asked = null,
    /// Kept for the tool's next use, while it stays chosen
    /// (`Options.memory`). A constant.
    memory: []const u8 = "",
    /// What the preview is said to be: its box, and how it is divided.
    plan: ?job.Plan = null,
    /// A style made for new text, for the app to go on with.
    label_style: ?layout.model.StyleId = null,
    /// Why it was refused; what is said when it is done. Each constant.
    why: []const u8 = "",
    note: []const u8 = "",
    suggest: job.Suggestion = .{},

    pub const Error = error{ Refused, Canceled, OutOfMemory };

    /// Does an action of the document's: what it returned. One that can't
    /// be done refuses the whole run.
    pub fn do(m: *Maker, comptime tag: history.Tag, args: history.Args(@tagName(tag))) Error!history.Result(@tagName(tag)) {
        return m.doOr(tag, args, "That change could not be made. ");
    }

    /// `do`, refused for the reason `why`.
    pub fn doOr(m: *Maker, comptime tag: history.Tag, args: history.Args(@tagName(tag)), why: []const u8) Error!history.Result(@tagName(tag)) {
        if (m.stop) |s| if (s.asked(s.ctx)) return error.Canceled;
        return m.done.doIn(m.doc, tag, args, if (m.done.log.items.len == 0) .new else .join) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => m.refuse(why),
        };
    }

    /// Nothing is made, for this reason; the same is asked again.
    pub fn refuse(m: *Maker, why: []const u8) error{Refused} {
        m.why = why;
        return error.Refused;
    }
};
