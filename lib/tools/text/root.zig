//! Text typed in a field, made with the same kit as every other tool
//! (`../root.zig`, docs/tools.md; Mnemopyx, 2026-12-26: "Text field entry
//! has different rules than document editing. Doc editing makes live
//! changes and text field entry is transactional."). There is one tool,
//! `field`: the keyboard entering a field chooses it, what is typed is
//! aimed, read each time as it would be if it were accepted; Enter, or
//! leaving the field, is the answer; Escape goes back to what the field
//! held. What is accepted is the caller's to make one action of.
//!
//! What a field reads its text as is its own (`Read`): a number and its
//! unit, a colour, a name. The machine knows only whether it will do, and
//! why not.

const std = @import("std");
const layout = @import("graven_layout");
const kit = @import("../kit.zig");
const Allocator = std.mem.Allocator;

pub const Session = @import("../session.zig").Session(World);

const of_text = kit.Kit(World);
pub const Answers = of_text.Answers;
pub const Tool = of_text.Tool;

/// Text typed in a field, from where the keyboard entered it. On until
/// the keyboard leaves: after Enter, the next edit is of what was
/// accepted.
pub const field: Tool = .{
    .name = "field",
    .next = of_text.asks(&.{.{ .kind = .text, .ask = "Type what it is to be. " }}),
    .make = make,
    .after = .stay,
    .example = &.{.of("12")},
};

fn make(m: *Maker, c: Answers) Maker.Error!void {
    const t = c[0].text;
    if (std.mem.eql(u8, t, m.held)) return;
    if (m.read.why(t)) |no| return m.refuse(no);
    m.text = t;
}

/// How a field reads its text.
pub const Read = struct {
    of: *const anyopaque,
    f: *const fn (of: *const anyopaque, text: []const u8) ?[]const u8,

    /// Why `text` will not do (constant); null: it will.
    pub fn why(r: Read, text: []const u8) ?[]const u8 {
        return r.f(r.of, text);
    }

    /// Anything will do.
    pub const any: Read = .{ .of = &{}, .f = struct {
        fn f(_: *const anyopaque, _: []const u8) ?[]const u8 {
            return null;
        }
    }.f };
};

/// What a field held when the edit began.
pub const Held = struct { text: []const u8 };

pub const Answer = struct {
    /// (Text is nowhere on a plane.)
    at: layout.geom.Point = .{ .x = 0, .y = 0 },
    /// Only until the event it is given in is over.
    text: []const u8,
    /// Tells it from other text typed in the same place.
    mark: u64,
    click: bool = false,

    pub fn of(text: []const u8) Answer {
        return .{ .text = text, .mark = std.hash.Wyhash.hash(0, text) };
    }
};

pub const Kind = enum { text };
pub const Options = struct {};
pub const Conditions = struct { options: Options = .{}, read: Read = .any };

pub const Maker = struct {
    held: []const u8,
    read: Read,
    /// What is accepted; null: nothing has changed.
    text: ?[]const u8 = null,
    why: []const u8 = "",

    pub const Error = error{ Refused, OutOfMemory };

    pub fn refuse(m: *Maker, why: []const u8) error{Refused} {
        m.why = why;
        return error.Refused;
    }
};

/// What came of it.
pub const Made = struct {
    tool: *const Tool,
    /// Accepted, not a trial.
    final: bool,
    rev: u64,
    refused: ?[]const u8 = null,
    /// The answer's own, as short-lived; null: nothing has changed.
    text: ?[]const u8 = null,
    next: ?Answer = null,

    pub fn drop(_: *Made) void {}
};

const World = struct {
    pub const Subject = Held;
    pub const Kind = @import("root.zig").Kind;
    pub const Answer = @import("root.zig").Answer;
    pub const Id = void;
    pub const Options = @import("root.zig").Options;
    pub const Conditions = @import("root.zig").Conditions;
    pub const Maker = @import("root.zig").Maker;
    pub const Made = @import("root.zig").Made;
    pub const Lane = @import("../here.zig").Here(Job);
    pub const Key = void;

    pub const Base = struct {
        gpa: Allocator,
        held: []const u8,
        rev: u64,

        pub fn make(gpa: Allocator, of: *const Held, rev: u64) !*Base {
            const b = try gpa.create(Base);
            errdefer gpa.destroy(b);
            b.* = .{ .gpa = gpa, .held = try gpa.dupe(u8, of.text), .rev = rev };
            return b;
        }

        pub fn letGo(b: *Base) void {
            b.gpa.free(b.held);
            b.gpa.destroy(b);
        }
    };

    pub const Job = struct {
        base: *const Base,
        tool: *const Tool,
        given: Answers,
        final: bool,
        read: Read,

        pub const Result = World.Made;

        pub fn init(base: *const Base, tool: *const Tool, given: Answers, _: usize, final: bool, c: World.Conditions) error{}!Job {
            return .{ .base = base, .tool = tool, .given = given, .final = final, .read = c.read };
        }

        pub fn deinit(_: *Job) void {}

        pub fn drop(m: *World.Made) void {
            m.drop();
        }

        pub fn run(j: *Job) !World.Made {
            var out: World.Made = .{ .tool = j.tool, .final = j.final, .rev = j.base.rev };
            var m: World.Maker = .{ .held = j.base.held, .read = j.read };
            j.tool.make(&m, j.given) catch |err| switch (err) {
                error.Refused => out.refused = m.why,
                error.OutOfMemory => |e| return e,
            };
            out.text = m.text;
            return out;
        }
    };

    pub fn key(_: *const World.Conditions) Key {}

    pub fn admits(_: World.Kind, _: *const Held, _: *const World.Conditions, _: World.Answer) bool {
        return true;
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
