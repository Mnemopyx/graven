//! Tools that work on the canvas's document, made with the same kit as the
//! sketch's (`../root.zig`, docs/tools.md): questions, and a `make` that
//! turns the answers into actions. **A new one is a file here and a line in
//! `all`.** `shape.zig` is the example to copy.
//!
//! `make` runs on a lane in a copy of the document and does the document's
//! own actions there (`Maker.do`). What it made is shown in place of the
//! document while the pointer goes on, and nothing is written in its history
//! until the last answer, when the same actions are taken in as one step
//! (`History.adopt`). Let go of, the document is put back as it was.

const std = @import("std");
const layout = @import("graven_layout");
const kit = @import("../kit.zig");
const job = @import("job.zig");

pub const Model = layout.Model;
pub const History = layout.history.History;
pub const Point = layout.geom.Point;
pub const Box = layout.geom.Box;
pub const ObjectId = layout.model.ObjectId;
pub const Parent = layout.model.Parent;
pub const ConstraintEnd = layout.model.ConstraintEnd;

pub const Maker = @import("maker.zig").Maker;
pub const Options = job.Options;
pub const Conditions = job.Conditions;
pub const Made = job.Made;
pub const Plan = job.Plan;
pub const Choice = job.Choice;
pub const Suggestion = job.Suggestion;
pub const Session = @import("../session.zig").Session(World);
pub const Escape = kit.Escape;

const of_canvas = kit.Kit(World);
pub const most = kit.most;
pub const Answers = of_canvas.Answers;
pub const Question = of_canvas.Question;
pub const Tool = of_canvas.Tool;
pub const Run = of_canvas.Run;
pub const asks = of_canvas.asks;
pub const Counted = of_canvas.Counted;
pub const counts = of_canvas.counts;

/// Every tool that works on the canvas's document.
pub const all = [_]*const Tool{
    &@import("shape.zig").tool,
    &@import("hole.zig").tool,
    &@import("array.zig").tool,
    &@import("tracks.zig").tool,
    &@import("figure.zig").tool,
    &@import("construction.zig").tool,
    &@import("constrain.zig").tool,
    &@import("join.zig").tool,
    &@import("transform.zig").tool,
    &@import("area.zig").tool,
    &@import("plane.zig").tool,
    &@import("paste.zig").tool,
    &project,
    &stamp,
    &drag,
    &box,
};

/// Moving, sizing or bending what is there: begun by a press on it.
pub const drag = @import("drag.zig").tool;
/// Choosing what is in a box dragged out over nothing.
pub const box = @import("area.zig").box;
pub const project = @import("project.zig").tool;
/// Panel editing: tiles put at points of a panel's grid.
pub const stamp = @import("stamp.zig").tool;
/// The panel at a place: the one chosen, or the last drawn there.
pub const panelAt = @import("hole.zig").panelAt;
/// Whether a sketch can go through what a face is of.
pub const projectTakes = @import("project.zig").takes;
/// How a chosen object is turned, skewed and scaled.
pub const transform = @import("transform.zig");
/// The track's path, along and across it.
pub const path = @import("path.zig");
pub const keepProportions = @import("drag.zig").keepProportions;
pub const proportionsOf = @import("drag.zig").proportionsOf;

/// The tool of that name, if it is one of the kit's.
pub fn byName(name: []const u8) ?*const Tool {
    for (all) |t| if (std.mem.eql(u8, t.name, name)) return t;
    return null;
}

pub const Edges = struct { left: bool = false, right: bool = false, bottom: bool = false, top: bool = false };

/// A face touched in a 3D view: what it is of, and the plane touching it
/// there (of a 3D reference: in its own frame).
pub const Face = struct {
    of: union(enum) {
        /// The canvas's plane, a panel: what stands in the space itself.
        nothing,
        generated: ObjectId,
        reference: ObjectId,
    },
    plane: layout.model.RefPlane,
};

/// What an answer is on.
pub const On = union(enum) {
    nothing,
    /// What is chosen, all of it.
    chosen,
    /// One object, held by a point of it: the ways it may go.
    object: struct { id: ObjectId, x: bool = true, y: bool = true },
    /// Edges of one object: those its constraints let go.
    edges: struct { id: ObjectId, edges: Edges },
    /// A constraint's dimension: its value, or its line.
    dimension: struct { id: ObjectId, value: bool },
    panel: ObjectId,
    generated: ObjectId,
    model: ObjectId,
    /// A track's path, `across` it: at a point of it, or (`.none`) between.
    path: struct { parent: Parent, region: usize, point: ObjectId = .none, across: f64 },
    /// An edge, a middle or an origin, for a constraint.
    feature: ConstraintEnd,
    track: struct { parent: Parent, region: usize },
    face: Face,
    /// A point of the grid tiles are put on.
    node: Node,
};

pub const Node = struct { col: u32, row: u32 };

pub const Answer = struct {
    /// Canvas mm.
    at: Point,
    on: On = .nothing,
    /// Where the pointer was, before `at` snapped, for a tool that is told
    /// what is there (an extension's).
    pointed: ?Point = null,
    /// The press before it was let go where it was (`Tool.click`).
    click: bool = false,
};

pub const Kind = enum {
    /// Anywhere, snapped to what is there.
    place,
    /// Where the pointer is, snapped to nothing.
    free,
    /// Something to move. What is held snaps as it goes, not the pointer.
    grip,
    /// Where what is held is let go: the pointer's way from the press, as
    /// the thing held snaps.
    goes,
    /// A feature of an object.
    feature,
    /// A track.
    track,
    /// A face, in a 3D view.
    face,
    /// A point of the grid tiles are put on.
    node,
};

const World = struct {
    pub const Subject = Model;
    pub const Kind = @import("root.zig").Kind;
    pub const Answer = @import("root.zig").Answer;
    pub const Id = ObjectId;
    pub const Options = job.Options;
    pub const Conditions = job.Conditions;
    pub const Maker = @import("maker.zig").Maker;
    pub const Base = job.Base;
    pub const Job = job.Job;
    pub const Made = job.Made;
    pub const Lane = job.Lane;
    pub const Key = job.Options;

    pub fn key(c: *const job.Conditions) Key {
        return c.options;
    }

    pub fn admits(k: @This().Kind, m: *const Model, c: *const job.Conditions, a: @This().Answer) bool {
        return switch (k) {
            .place, .free, .goes => true,
            .grip => @import("drag.zig").grips(m, c, a.on),
            .feature => a.on == .feature,
            .track => a.on == .track,
            .face => a.on == .face,
            .node => a.on == .node,
        };
    }

    pub const Offers = struct {};
    pub const Taken = struct {};

    pub fn take(_: *Taken, a: @This().Answer) @This().Answer {
        return a;
    }

    pub const Way = ?void;

    pub fn follow(_: *Way, _: @This().Kind, _: []const @This().Answer, _: *const job.Options, a: @This().Answer) @This().Answer {
        return a;
    }
};

pub fn dist(p: Point, q: Point) f64 {
    return std.math.hypot(p.x - q.x, p.y - q.y);
}

pub fn between(p: Point, q: Point) Box {
    return .{ .x0 = @min(p.x, q.x), .y0 = @min(p.y, q.y), .x1 = @max(p.x, q.x), .y1 = @max(p.y, q.y) };
}
