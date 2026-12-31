//! What tools are, whatever they work on: a sketch (`root.zig`) or the
//! canvas's document (`canvas/root.zig`). A world `W` says what its tools
//! are asked and answered with, and how one is made off the event thread:
//!
//! | `W.` | |
//! |---|---|
//! | `Subject` | what is worked on, as the event thread has it |
//! | `Kind`, `Answer` | kinds of question, and an answer: `.at`, a place, at least |
//! | `Id` | what a click may choose for a tool that gathers |
//! | `Options`, `Conditions` | what tools are set to; what one is used under (`.options` among it) |
//! | `Maker` | what `make` is given |
//! | `Base`, `Job`, `Made`, `Lane` | the subject copied once a revision; `make` run on a lane from it; what came of it |
//! | `admits` | whether an answer will do for a question of that kind |
//! | `Key`, `key` | what of the conditions a preview depends on |
//! | `follow` | an answer, with what only the way there says filled in |
//! | `Offers` | what may be offered of an answer to a question |
//! | `Taken`, `take` | what of it is accepted so far; an answer, with that marked on it |

const std = @import("std");

pub const most = 4;

/// What escape does part way through a tool (Mnemopyx, 2026-12-23: a
/// setting, for every tool alike). With nothing given yet each lets the
/// tool go; a held one has one level only.
pub const Escape = enum {
    /// The last answer is taken back.
    back,
    /// The answers are dropped; the tool stays chosen.
    cancel,
    /// The tool is let go.
    deselect,
};

pub fn Kit(comptime W: type) type {
    return struct {
        pub const Answers = [most]W.Answer;

        pub const Question = struct {
            kind: W.Kind,
            /// What is asked: shown while it is, and when an answer will
            /// not do.
            ask: []const u8,
            /// What `make` holds of the answer, if it is accepted: offered
            /// while it is being placed, never made without (`Taken`).
            offers: W.Offers = .{},
            /// Its answer is given closer up than what the tool works on is
            /// seen: magnifying the view there is offered (Mnemopyx,
            /// 2026-12-27), never done unasked.
            fine: ?Fine = null,
            /// A distance whose direction counts too, shown and typed with it
            /// (`Maker.way`).
            turns: bool = false,
            /// What its answer sizes: typed, or stepped with + and -
            /// (Mnemopyx, 2026-12-29).
            size: Size = .none,
            /// The size is a radius: called so by the pointer.
            radius: bool = false,
            /// A box as high as it is wide (`size` = `.box`).
            square: bool = false,
        };

        pub const Size = enum {
            none,
            /// How far it is from the answer before, and which way it lies.
            last,
            /// Only how far, or only which way.
            far,
            way,
            /// A box's width and height, from the first answer.
            box,
            /// What `make` says (`Maker.size`), from `Answer.typed` when that
            /// is given.
            made,
        };

        /// What a count was made, and what it is of.
        pub const Counted = struct { what: []const u8, n: u32 };

        /// A tool's `count` of the option at `path`, from `lo` to `hi`.
        pub fn counts(comptime what: []const u8, comptime path: anytype, comptime lo: u32, comptime hi: u32) *const fn (*W.Options, i32) ?Counted {
            return struct {
                fn f(o: *W.Options, by: i32) ?Counted {
                    const n: *u32 = if (path.len == 1) &@field(o, @tagName(path[0])) else &@field(@field(o, @tagName(path[0])), @tagName(path[1]));
                    n.* = @intCast(std.math.clamp(@as(i64, n.*) + by, lo, hi));
                    return .{ .what = what, .n = n.* };
                }
            }.f;
        }

        /// What to magnify: about `at`, a place `across` wide, mm (null: not
        /// known yet).
        pub const Fine = struct { at: @FieldType(W.Answer, "at"), across: ?f64 = null };

        pub const Tool = struct {
            /// As its action and icon are called.
            name: []const u8,
            /// What is asked next, given the answers so far; null: nothing
            /// more.
            next: *const fn (given: []const W.Answer, o: *const W.Options) ?Question = asksNothing,
            /// What is asked, written down, in place of `next`: a tool that is
            /// not of Graven's own code (an extension's: `of`).
            list: []const Question = &.{},
            /// What `make` finds its tool's own by, where one `make` serves
            /// several (`Maker.tool`).
            of: ?*const anyopaque = null,
            /// Why the last of `given` will not do, beyond its question's
            /// kind; null: it will. It may be changed to what is meant (an
            /// end, to its curve). Quick: asked on the event thread.
            check: ?*const fn (s: *const W.Subject, given: []W.Answer) ?[]const u8 = null,
            /// A tool that works on what is chosen: whether a click there
            /// answers, or chooses.
            gather: ?*const fn (s: *const W.Subject, c: *const W.Conditions, a: W.Answer) Gather = null,
            /// Whether what `a` is on can hold what its question offers to
            /// hold there, given the answers before; null: always. Quick:
            /// asked on the event thread, for what is offered. A held one is
            /// asked only once something is held.
            holds: ?*const fn (s: *const W.Subject, given: []const W.Answer, a: W.Answer) bool = null,
            /// Shows something from before its first answer, though that is
            /// not its last (`Maker.n` says how many there are).
            early: bool = false,
            /// Fills in the answers after `c[n]` (the pointer), not given
            /// yet, for the preview.
            stand: *const fn (c: *Answers, n: usize) void = standHere,
            /// Makes it, of all the answers: sub-actions through `m`, or a
            /// refusal (`m.refuse`). Called for previews and for the result
            /// alike.
            make: *const fn (m: *W.Maker, c: Answers) W.Maker.Error!void,
            /// Once made: on for another, or let go.
            after: enum { stay, leave },
            /// Begun by a press on what it works on, not chosen: the press
            /// is the first answer, the release the last, and one that has
            /// not moved is a click.
            held: bool = false,
            /// Every tool chosen is used by clicks or by drags alike: a press
            /// is an answer, and its release, having moved, is the next
            /// (Mnemopyx, 2026-12-30). This is of a press let go where it
            /// was: one answer, or the next too (`Answer.click`).
            click: enum { one, both } = .one,
            /// Its shape is about its first answer. There on a guide's
            /// centre, it is held to the symmetry (`guides.zig`): this brings
            /// the other answers to what fits, or says why nothing does.
            centred: if (@hasDecl(W, "About")) ?*const fn (f: *const W.About, c: *Answers, o: *const W.Options) ?[]const u8 else void = if (@hasDecl(W, "About")) null else {},
            /// What was chosen may not be there after.
            unchoose: bool = false,
            /// Changes only what is chosen, not what it works on: no undo
            /// step.
            only_chooses: bool = false,
            /// Makes what was copied (`Conditions.clip`).
            pastes: bool = false,
            /// Some question of it is `fine`: its options have Magnify.
            fine: bool = false,
            /// How many of something it makes: `by` more (less, negative), as
            /// far as there may be. The keys [ and ] while drawing (Mnemopyx,
            /// 2026-12-29). Null: with these options, of nothing.
            count: ?*const fn (o: *W.Options, by: i32) ?Counted = null,
            /// Answers that make something of the example, for the tests,
            /// and what is chosen for them.
            example: []const W.Answer = &.{},
            example_chosen: []const W.Id = &.{},

            /// What is asked next, given the answers so far.
            pub fn question(t: *const Tool, given: []const W.Answer, o: *const W.Options) ?Question {
                if (t.list.len == 0) return t.next(given, o);
                return if (given.len < t.list.len) t.list[given.len] else null;
            }
        };

        pub const Gather = union(enum) {
            answers,
            /// This is chosen too.
            chooses: W.Id,
            /// Neither, for this reason.
            neither: []const u8,
        };

        /// A tool half used: all there is to it.
        pub const Run = struct {
            tool: ?*const Tool = null,
            given: Answers = undefined,
            n: usize = 0,
            /// What is held, or dragged out, has left where it was pressed.
            moved: bool = false,

            /// What is asked now.
            pub fn question(r: *const Run, o: *const W.Options) ?Question {
                return (r.tool orelse return null).question(r.given[0..r.n], o);
            }
        };

        /// Questions that do not depend on the answers.
        pub fn asks(comptime list: []const Question) *const fn ([]const W.Answer, *const W.Options) ?Question {
            comptime std.debug.assert(list.len <= most);
            return struct {
                fn f(given: []const W.Answer, _: *const W.Options) ?Question {
                    return if (given.len < list.len) list[given.len] else null;
                }
            }.f;
        }

        fn asksNothing(_: []const W.Answer, _: *const W.Options) ?Question {
            return null;
        }

        /// Answers not given yet are where the pointer is.
        pub fn standHere(c: *Answers, n: usize) void {
            for (c[n + 1 ..]) |*x| x.* = c[n];
        }
    };
}
