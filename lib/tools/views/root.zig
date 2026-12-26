//! Tools that work on the window's views and their tabs (`lib/ui`
//! `views.zig`), made with the same kit as the sketch's, the canvas's and
//! the sheet's (`../root.zig`, docs/tools.md). **A new one is a file here
//! and a line in `all`.**
//!
//! `make` says what is done to the tabs (`Maker.do`), tried on a copy of
//! the layout, which is small. The layout itself is changed by the last
//! answer only. It is not the document: there is no undo step.

const std = @import("std");
const ui = @import("graven_ui");
const layout = @import("graven_layout");
const kit = @import("../kit.zig");
const Allocator = std.mem.Allocator;

pub const Layout = ui.views.Layout;
pub const Action = ui.views.Action;
pub const Place = ui.views.Place;
pub const Point = layout.geom.Point;

pub const Session = @import("../session.zig").Session(World);

const of_views = kit.Kit(World);
pub const Answers = of_views.Answers;
pub const Question = of_views.Question;
pub const Tool = of_views.Tool;
pub const asks = of_views.asks;

/// Every tool that works on the views.
pub const all = [_]*const Tool{&move};

/// A tab dragged to another place.
pub const move = @import("move.zig").tool;

pub const Answer = struct {
    /// Where on the screen, in points, y down.
    at: Point,
    /// The view whose tab is there.
    view: ?u8 = null,
    /// Where a tab let go there goes.
    to: ?Place = null,
    /// The press before it was let go where it was (`Tool.click`).
    click: bool = false,
};

pub const Kind = enum {
    /// An open view's tab.
    tab,
    /// Where what is held is let go.
    goes,
};

pub const Options = struct {};
pub const Conditions = struct { options: Options = .{} };

/// What a tool of the views makes with.
pub const Maker = struct {
    /// The layout, as it will be.
    trial: Layout,
    action: ?Action = null,
    why: []const u8 = "",

    pub const Error = error{ Refused, OutOfMemory };

    /// What is done, one thing a run; refused when it changes nothing.
    pub fn do(m: *Maker, a: Action) error{Refused}!void {
        std.debug.assert(m.action == null);
        if (!m.trial.do(a)) return error.Refused;
        m.action = a;
    }
};

/// What came of it.
pub const Made = struct {
    tool: *const Tool,
    /// Of the last answer, not a preview.
    final: bool,
    rev: u64,
    refused: ?[]const u8 = null,
    action: ?Action = null,
    next: ?Answer = null,

    pub fn drop(_: *Made) void {}
};

const World = struct {
    pub const Subject = Layout;
    pub const Kind = @import("root.zig").Kind;
    pub const Answer = @import("root.zig").Answer;
    pub const Id = void;
    pub const Options = @import("root.zig").Options;
    pub const Conditions = @import("root.zig").Conditions;
    pub const Maker = @import("root.zig").Maker;
    pub const Made = @import("root.zig").Made;
    pub const Lane = @import("../here.zig").Here(Job);
    pub const Key = void;

    /// The layout itself, read only while a job is posted.
    pub const Base = struct {
        gpa: Allocator,
        of: *const Layout,
        rev: u64,

        pub fn make(gpa: Allocator, of: *const Layout, rev: u64) !*Base {
            const b = try gpa.create(Base);
            b.* = .{ .gpa = gpa, .of = of, .rev = rev };
            return b;
        }

        pub fn letGo(b: *Base) void {
            b.gpa.destroy(b);
        }
    };

    pub const Job = struct {
        base: *const Base,
        tool: *const Tool,
        given: Answers,
        final: bool,

        pub const Result = World.Made;

        pub fn init(base: *const Base, tool: *const Tool, given: Answers, _: usize, final: bool, _: World.Conditions) error{}!Job {
            return .{ .base = base, .tool = tool, .given = given, .final = final };
        }

        pub fn deinit(_: *Job) void {}

        pub fn drop(m: *World.Made) void {
            m.drop();
        }

        pub fn run(j: *Job) !World.Made {
            var out: World.Made = .{ .tool = j.tool, .final = j.final, .rev = j.base.rev };
            var m: World.Maker = .{ .trial = j.base.of.* };
            j.tool.make(&m, j.given) catch |err| switch (err) {
                error.Refused => out.refused = m.why,
                error.OutOfMemory => |e| return e,
            };
            out.action = m.action;
            return out;
        }
    };

    pub fn key(_: *const World.Conditions) Key {}

    pub fn admits(k: World.Kind, l: *const Layout, _: *const World.Conditions, a: World.Answer) bool {
        return switch (k) {
            .tab => if (a.view) |v| v < ui.views.max_views and l.open[v] else false,
            .goes => a.to != null,
        };
    }

    pub const Offers = struct {};
    pub const Taken = struct {};

    pub fn take(_: *Taken, a: World.Answer) World.Answer {
        return a;
    }

    pub const Way = ?void;

    pub fn follow(_: *Way, _: World.Kind, _: []const World.Answer, _: *const World.Options, a: World.Answer) World.Answer {
        return a;
    }
};
