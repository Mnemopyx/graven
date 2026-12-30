//! The one machine every tool runs in: none chosen, asking, making. Its
//! functions are the events (docs/tools.md), never keys or buttons, and are
//! the event thread's; none waits for work.

const std = @import("std");
const jobs = @import("graven_jobs");
const kit = @import("kit.zig");

fn dist(p: anytype, q: @TypeOf(p)) f64 {
    return std.math.hypot(p.x - q.x, p.y - q.y);
}

/// The machine for tools of world `W` (kit.zig).
pub fn Session(comptime W: type) type {
    return struct {
        const Self = @This();
        const K = kit.Kit(W);
        const Tool = K.Tool;
        const Answer = W.Answer;

        gpa: std.mem.Allocator,
        lane: W.Lane,
        base: ?*W.Base = null,
        run: K.Run = .{},
        /// All answered, and being made; `run` keeps the answers until then.
        making: bool = false,
        /// Answers and choices made meanwhile, in order.
        later: std.ArrayList(Later) = .empty,
        /// The newest preview done; it stays until the next is.
        shown: ?W.Made = null,
        /// Counts what `shown` has been.
        shown_turn: u64 = 0,
        /// Why the newest preview would be refused, as an answer (a constant).
        wont: ?[]const u8 = null,
        /// What the newest preview asked for is of.
        aimed: ?Aimed = null,
        /// What the tools are set to, as last seen.
        options: W.Options = .{},
        /// A click that chose something for the tool to work on, for the
        /// caller to take.
        gathered: ?W.Id = null,
        /// Why an answer given by letting go will not do, for the caller to
        /// say.
        refused: ?[]const u8 = null,
        /// The next run's first answer, from the one just made.
        goes_on: ?Answer = null,
        /// The pointer's way to the answer, where that matters (`W.follow`).
        way: W.Way = null,
        /// What is accepted of the constraints offered of the answer being
        /// placed.
        taken: W.Taken = .{},

        /// A held tool let go, not having moved, while something else was being
        /// made: the click it was, for the caller to take.
        clicked: ?Answer = null,

        /// Escaped since the last answer: a press still held is not let go
        /// of as one.
        escaped: bool = false,

        const Later = union(enum) {
            choose: ?*const Tool,
            answer: Answer,
            release: struct { at: Answer, slack: f64 },
        };
        const Aimed = struct { at: Answer, n: usize, rev: u64, key: W.Key };

        /// What is worked on now, at the document's revision `rev`, and what a
        /// tool is used under.
        pub const View = struct { of: *const W.Subject, rev: u64, conditions: W.Conditions = .{} };

        pub fn init(gpa: std.mem.Allocator, host: *jobs.Host) Self {
            return .{ .gpa = gpa, .lane = .init(host) };
        }

        pub fn deinit(s: *Self) void {
            s.drop();
            s.lane.deinit();
            s.later.deinit(s.gpa);
        }

        /// The tool chosen, once what is being made is.
        pub fn chosen(s: *const Self) ?*const Tool {
            var i = s.later.items.len;
            while (i > 0) {
                i -= 1;
                if (s.later.items[i] == .choose) return s.later.items[i].choose;
            }
            return s.run.tool;
        }

        /// Whether something is held and has moved: a drag, not yet let go.
        pub fn dragging(s: *const Self) bool {
            const t = s.run.tool orelse return false;
            return t.held and s.run.n > 0 and s.run.moved and !s.making;
        }

        /// Whether something is still to come: work, or a result to take.
        pub fn busy(s: *Self) bool {
            return s.making or s.lane.busy();
        }

        /// Another tool, or none. What is being made is finished first.
        pub fn choose(s: *Self, t: ?*const Tool) void {
            if (s.making) return s.later.append(s.gpa, .{ .choose = t }) catch {};
            s.stopPreviews();
            s.run = .{ .tool = t };
            s.way = null;
            s.taken = .{};
        }

        /// What is asked now.
        pub fn question(s: *const Self) ?K.Question {
            return s.run.question(&s.options);
        }

        fn follow(s: *Self, k: W.Kind, a: Answer) Answer {
            return W.follow(&s.way, k, s.run.given[0..s.run.n], &s.options, a);
        }

        /// The pointer is at `at` (null: nowhere a preview could be of). `slack`
        /// (mm): how far a held tool may go and still be a click.
        pub fn aim(s: *Self, view: View, at: ?Answer, slack: f64) void {
            if (s.making) return;
            s.options = view.conditions.options;
            const t = s.run.tool orelse return;
            var a = at orelse return s.stopPreviews();
            if (t.held) {
                if (s.run.n == 0) return;
                if (!s.run.moved and !(dist(s.run.given[0].at, a.at) > slack)) return;
                s.run.moved = true;
            }
            // (A click of it means something else than a drag.)
            if (t.click == .both and s.run.n > 0 and !s.run.moved) {
                if (!(dist(s.run.given[s.run.n - 1].at, a.at) > slack)) return;
                s.run.moved = true;
            }
            const q = s.question() orelse return;
            a = s.follow(q.kind, W.take(&s.taken, a));
            if (t.gather) |f| if (s.run.n == 0 and f(view.of, &view.conditions, a) != .answers) return s.stopPreviews();
            if (!W.admits(q.kind, view.of, &view.conditions, a)) return s.stopPreviews();
            var given = s.run.given;
            given[s.run.n] = a;
            // Before the first answer, only what one answer makes.
            if (s.run.n == 0 and !t.early and t.question(given[0..1], &s.options) != null) return;
            if (t.check) |f| if (f(view.of, given[0 .. s.run.n + 1]) != null) return s.stopPreviews();
            const now: Aimed = .{ .at = a, .n = s.run.n, .rev = view.rev, .key = W.key(&view.conditions) };
            if (s.aimed) |was| if (std.meta.eql(was, now)) return;
            t.stand(&given, s.run.n);
            s.post(view, given, s.run.n + 1, false) catch return;
            s.aimed = now;
        }

        /// An answer to what is asked; what is said when it will not do (the
        /// same is asked still).
        pub fn answer(s: *Self, view: View, a: Answer) ?[]const u8 {
            s.escaped = false;
            const why = s.takeIn(view, W.take(&s.taken, a));
            if (why == null) s.taken = .{};
            return why;
        }

        /// `answer`, what is accepted marked on it.
        fn takeIn(s: *Self, view: View, a: Answer) ?[]const u8 {
            if (s.making) {
                s.later.append(s.gpa, .{ .answer = a }) catch {};
                return null;
            }
            s.options = view.conditions.options;
            const t = s.run.tool orelse return null;
            const q = s.question() orelse return null;
            if (t.gather) |f| if (s.run.n == 0) switch (f(view.of, &view.conditions, a)) {
                .answers => {},
                .chooses => |g| {
                    s.gathered = g;
                    return null;
                },
                .neither => |why| return why,
            };
            if (!W.admits(q.kind, view.of, &view.conditions, a)) return q.ask;
            s.run.given[s.run.n] = s.follow(q.kind, a);
            if (t.check) |f| if (f(view.of, s.run.given[0 .. s.run.n + 1])) |why| return why;
            s.run.n += 1;
            // What was being worked out was of a place not given.
            s.lane.cancel();
            s.aimed = null;
            if (s.question() != null) return null;
            s.post(view, s.run.given, s.run.n, true) catch {
                s.run.n -= 1;
                return "That change could not be made. ";
            };
            s.making = true;
            return null;
        }

        /// A press let go at `a`, more than `slack` from it or not. Of a tool
        /// chosen: having moved, the next answer, whichever that is; not
        /// having moved, a click, whose press was the answer. Of a held tool:
        /// the last answer, or, not having moved, a click on what was pressed
        /// (returned; nothing is made).
        pub fn release(s: *Self, view: View, a: Answer, slack: f64) ?Answer {
            if (s.making) {
                // (Of the run after: nothing, unless that has begun by then.)
                if (s.chosen() != null) s.later.append(s.gpa, .{ .release = .{ .at = a, .slack = slack } }) catch {};
                return null;
            }
            const t = s.run.tool orelse return null;
            if (s.run.n == 0 or s.escaped) return null;
            if (!t.held) {
                // Dragged out: where it is let go is the next answer; let go
                // where it was pressed, that is asked still, or given too.
                const moved = dist(s.run.given[s.run.n - 1].at, a.at) > slack;
                if (!moved and t.click == .one) return null;
                var b = a;
                b.click = !moved;
                if (s.answer(view, b)) |why| s.refused = why;
                return null;
            }
            if (dist(s.run.given[0].at, a.at) > slack) s.run.moved = true;
            if (s.run.moved) {
                if (s.answer(view, a) != null) s.choose(null);
                return null;
            }
            const pressed = s.run.given[0];
            s.choose(null);
            return pressed;
        }

        /// Escape: whatever is being asked or made, at once. Whether there was
        /// anything of the kit's to escape from.
        pub fn escape(s: *Self, how: kit.Escape) bool {
            const t = s.run.tool orelse return false;
            s.later.clearRetainingCapacity();
            s.escaped = true;
            s.making = false;
            s.stopPreviews();
            s.way = null;
            s.taken = .{};
            const n = s.run.n;
            s.run = if (n == 0 or t.held) .{} else switch (how) {
                .back => .{ .tool = t, .given = s.run.given, .n = n - 1 },
                .cancel => .{ .tool = t },
                .deselect => .{},
            };
            return true;
        }

        /// The sketch is closed, or another document opened: all of it goes.
        pub fn drop(s: *Self) void {
            s.later.clearRetainingCapacity();
            s.making = false;
            s.stopPreviews();
            s.run = .{};
            s.taken = .{};
            if (s.base) |b| b.letGo();
            s.base = null;
        }

        pub const Outcome = union(enum) {
            /// For the document, as one step (`Made.handOver`). The caller's to
            /// drop, and then to call `handedOver`.
            made: W.Made,
            /// Why nothing was made; asked again.
            refused: []const u8,
        };

        /// Once a frame: takes what is done. A result that is of the sketch as
        /// it was before some other change is made again.
        pub fn tick(s: *Self, view: View) ?Outcome {
            const d = s.lane.take() orelse return null;
            var m = d.result catch return if (s.making) s.failed("That change could not be made. ") else null;
            if (!m.final) {
                if (s.shown) |*x| x.drop();
                s.shown = m;
                s.shown_turn += 1;
                s.wont = m.refused;
                if (m.refused != null) s.unshow();
                return null;
            }
            if (m.rev != view.rev) {
                m.drop();
                s.post(view, s.run.given, s.run.n, true) catch return s.failed("That change could not be made. ");
                return null;
            }
            if (m.refused) |why| {
                defer m.drop();
                // (A reason is a constant.)
                return s.failed(why);
            }
            s.goes_on = m.next;
            return .{ .made = m };
        }

        fn failed(s: *Self, why: []const u8) Outcome {
            const t = s.run.tool.?;
            s.making = false;
            s.later.clearRetainingCapacity();
            s.stopPreviews();
            s.run = if (t.held) .{} else .{ .tool = t, .given = s.run.given, .n = s.run.n - 1 };
            return .{ .refused = why };
        }

        /// The document has what was made (`view` is of after): the tool starts
        /// again or is let go, and answers given meanwhile are its first.
        pub fn handedOver(s: *Self, view: View) void {
            const t = s.run.tool orelse return;
            s.making = false;
            s.stopPreviews();
            s.run = .{ .tool = if (t.after == .stay) t else null };
            s.way = null;
            if (s.goes_on) |a| if (s.run.tool != null) {
                s.run.given[0] = a;
                s.run.n = 1;
            };
            s.goes_on = null;
            while (s.later.items.len > 0 and !s.making) switch (s.later.orderedRemove(0)) {
                .choose => |x| s.choose(x),
                .answer => |a| _ = s.takeIn(view, a),
                .release => |r| s.clicked = s.release(view, r.at, r.slack),
            };
        }

        fn post(s: *Self, view: View, given: K.Answers, n: usize, final: bool) !void {
            if (s.base == null or s.base.?.rev != view.rev) {
                const b = try W.Base.make(s.gpa, view.of, view.rev);
                if (s.base) |old| old.letGo();
                s.base = b;
            }
            const j = try W.Job.init(s.base.?, s.run.tool.?, given, n, final, view.conditions);
            _ = try s.lane.post(j);
        }

        fn stopPreviews(s: *Self) void {
            if (s.aimed != null or s.shown != null or s.lane.busy()) s.lane.cancel();
            s.aimed = null;
            s.wont = null;
            s.unshow();
        }

        fn unshow(s: *Self) void {
            if (s.shown) |*x| x.drop();
            s.shown = null;
        }
    };
}
