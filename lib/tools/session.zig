//! The one machine every tool runs in: none chosen, asking, making. Its
//! functions are the events (docs/tools.md), never keys or buttons, and are
//! the event thread's; none waits for work.

const std = @import("std");
const jobs = @import("graven_jobs");
const tools = @import("root.zig");
const job = @import("job.zig");
const skl = tools.skl;
const Tool = tools.Tool;
const Answer = tools.Answer;

pub const Session = struct {
    gpa: std.mem.Allocator,
    lane: job.Lane,
    base: ?*job.Base = null,
    run: tools.Run = .{},
    /// All answered, and being made; `run` keeps the answers until then.
    making: bool = false,
    /// Answers and choices made meanwhile, in order.
    later: std.ArrayList(Later) = .empty,
    /// The newest preview done; it stays until the next is.
    shown: ?tools.Made = null,
    /// What the newest preview asked for is of.
    aimed: ?Aimed = null,
    /// What the tools are set to, as last seen.
    options: tools.Options = .{},
    /// A click that chose something for the tool to work on, for the
    /// caller to take.
    gathered: ?skl.GeomId = null,
    /// The next run's first answer, from the one just made.
    goes_on: ?Answer = null,
    /// The pointer's way round, while a turn is asked.
    turn: ?tools.Turn = null,

    /// A held tool let go, not having moved, while something else was being
    /// made: the click it was, for the caller to take.
    clicked: ?Answer = null,

    const Later = union(enum) {
        choose: ?*const Tool,
        answer: Answer,
        release: struct { at: Answer, slack: f64 },
    };
    const Aimed = struct { at: Answer, n: usize, rev: u64, construction: bool, copies: tools.copies.Copies, options: tools.Options };

    /// The sketch now, at the document's revision `rev`, and what a tool is
    /// used under.
    pub const View = struct { sketch: *const skl.Sketch, rev: u64, conditions: tools.Conditions = .{} };

    pub fn init(gpa: std.mem.Allocator, host: *jobs.Host) Session {
        return .{ .gpa = gpa, .lane = .init(host) };
    }

    pub fn deinit(s: *Session) void {
        s.drop();
        s.lane.deinit();
        s.later.deinit(s.gpa);
    }

    /// The tool chosen, once what is being made is.
    pub fn chosen(s: *const Session) ?*const Tool {
        var i = s.later.items.len;
        while (i > 0) {
            i -= 1;
            if (s.later.items[i] == .choose) return s.later.items[i].choose;
        }
        return s.run.tool;
    }

    /// Whether something is held and has moved: a drag, not yet let go.
    pub fn dragging(s: *const Session) bool {
        const t = s.run.tool orelse return false;
        return t.held and s.run.n > 0 and s.run.moved and !s.making;
    }

    /// Whether something is still to come: work, or a result to take.
    pub fn busy(s: *Session) bool {
        return s.making or s.lane.busy();
    }

    /// Another tool, or none. What is being made is finished first.
    pub fn choose(s: *Session, t: ?*const Tool) void {
        if (s.making) return s.later.append(s.gpa, .{ .choose = t }) catch {};
        s.stopPreviews();
        s.run = .{ .tool = t };
        s.turn = null;
    }

    /// What is asked now.
    pub fn question(s: *const Session) ?tools.Question {
        return s.run.question(&s.options);
    }

    /// Answer `a` with how far round it is, when that is asked.
    fn follow(s: *Session, k: tools.Kind, a: Answer) Answer {
        if (k != .turn) {
            s.turn = null;
            return a;
        }
        const about = s.run.given[0].at;
        const first = s.run.given[1].at;
        if (s.turn == null and tools.dist(first, about) > s.options.zero) s.turn = .{ .from = tools.angle(about, first), .by = 0 };
        // At the centre the angle means nothing: as it was.
        if (tools.dist(a.at, about) > s.options.zero) {
            const now = tools.angle(about, a.at);
            if (s.turn) |*t| {
                const pi = std.math.pi;
                const step = @mod(now - t.from - t.by + pi, 2 * pi) - pi;
                t.by = std.math.clamp(t.by + step, -2 * pi, 2 * pi);
            } else s.turn = .{ .from = now, .by = 0 };
        }
        var out = a;
        out.turn = s.turn;
        return out;
    }

    /// The pointer is at `at` (null: nowhere a preview could be of). `slack`
    /// (mm): how far a held tool may go and still be a click.
    pub fn aim(s: *Session, view: View, at: ?Answer, slack: f64) void {
        if (s.making) return;
        s.options = view.conditions.options;
        const t = s.run.tool orelse return;
        var a = at orelse return s.stopPreviews();
        if (t.held) {
            if (s.run.n == 0) return;
            if (!s.run.moved and !(tools.dist(s.run.given[0].at, a.at) > slack)) return;
            s.run.moved = true;
        }
        const q = s.question() orelse return;
        a = s.follow(q.kind, a);
        if (t.gather) |f| if (s.run.n == 0 and f(view.sketch, &view.conditions, a) != .answers) return s.stopPreviews();
        if (!tools.admits(q.kind, view.sketch, view.conditions.chosen, a)) return s.stopPreviews();
        var given = s.run.given;
        given[s.run.n] = a;
        if (t.check) |f| if (f(view.sketch, given[0 .. s.run.n + 1]) != null) return s.stopPreviews();
        // Before the first answer, only what one answer makes.
        if (s.run.n == 0 and !t.early and t.next(given[0..1], &s.options) != null) return;
        // (A held tool's `chosen` cannot change under it.)
        const now: Aimed = .{ .at = a, .n = s.run.n, .rev = view.rev, .construction = view.conditions.construction, .copies = view.conditions.copies, .options = s.options };
        if (s.aimed) |was| if (std.meta.eql(was, now)) return;
        t.stand(&given, s.run.n);
        s.post(view, given, s.run.n + 1, false) catch return;
        s.aimed = now;
    }

    /// An answer to what is asked; what is said when it will not do (the
    /// same is asked still).
    pub fn answer(s: *Session, view: View, a: Answer) ?[]const u8 {
        if (s.making) {
            s.later.append(s.gpa, .{ .answer = a }) catch {};
            return null;
        }
        s.options = view.conditions.options;
        const t = s.run.tool orelse return null;
        const q = s.question() orelse return null;
        if (t.gather) |f| if (s.run.n == 0) switch (f(view.sketch, &view.conditions, a)) {
            .answers => {},
            .chooses => |g| {
                s.gathered = g;
                return null;
            },
            .neither => |why| return why,
        };
        if (!tools.admits(q.kind, view.sketch, view.conditions.chosen, a)) return q.ask;
        s.run.given[s.run.n] = s.follow(q.kind, a);
        if (t.check) |f| if (f(view.sketch, s.run.given[0 .. s.run.n + 1])) |why| return why;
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

    /// A held tool let go at `a`: the last answer, or, not having moved, a
    /// click on what was pressed (returned; nothing is made).
    pub fn release(s: *Session, view: View, a: Answer, slack: f64) ?Answer {
        if (s.making) {
            const next = s.chosen() orelse return null;
            if (next.held and s.later.items.len > 0) s.later.append(s.gpa, .{ .release = .{ .at = a, .slack = slack } }) catch {};
            return null;
        }
        const t = s.run.tool orelse return null;
        if (!t.held or s.run.n == 0) return null;
        if (tools.dist(s.run.given[0].at, a.at) > slack) s.run.moved = true;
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
    pub fn escape(s: *Session, how: tools.Escape) bool {
        const t = s.run.tool orelse return false;
        s.later.clearRetainingCapacity();
        s.making = false;
        s.stopPreviews();
        s.turn = null;
        const n = s.run.n;
        s.run = if (n == 0 or t.held) .{} else switch (how) {
            .back => .{ .tool = t, .given = s.run.given, .n = n - 1 },
            .cancel => .{ .tool = t },
            .deselect => .{},
        };
        return true;
    }

    /// The sketch is closed, or another document opened: all of it goes.
    pub fn drop(s: *Session) void {
        s.later.clearRetainingCapacity();
        s.making = false;
        s.stopPreviews();
        s.run = .{};
        if (s.base) |b| b.letGo();
        s.base = null;
    }

    pub const Outcome = union(enum) {
        /// For the document, as one step (`Made.handOver`). The caller's to
        /// drop, and then to call `handedOver`.
        made: tools.Made,
        /// Why nothing was made; asked again.
        refused: []const u8,
    };

    /// Once a frame: takes what is done. A result that is of the sketch as
    /// it was before some other change is made again.
    pub fn tick(s: *Session, view: View) ?Outcome {
        const d = s.lane.take() orelse return null;
        var m = d.result catch return if (s.making) s.failed("That change could not be made. ") else null;
        if (!m.final) {
            if (s.shown) |*x| x.drop();
            s.shown = m;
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

    fn failed(s: *Session, why: []const u8) Outcome {
        const t = s.run.tool.?;
        s.making = false;
        s.later.clearRetainingCapacity();
        s.stopPreviews();
        s.run = if (t.held) .{} else .{ .tool = t, .given = s.run.given, .n = s.run.n - 1 };
        return .{ .refused = why };
    }

    /// The document has what was made (`view` is of after): the tool starts
    /// again or is let go, and answers given meanwhile are its first.
    pub fn handedOver(s: *Session, view: View) void {
        const t = s.run.tool orelse return;
        s.making = false;
        s.stopPreviews();
        s.run = .{ .tool = if (t.after == .stay) t else null };
        s.turn = null;
        if (s.goes_on) |a| if (s.run.tool != null) {
            s.run.given[0] = a;
            s.run.n = 1;
        };
        s.goes_on = null;
        while (s.later.items.len > 0 and !s.making) switch (s.later.orderedRemove(0)) {
            .choose => |x| s.choose(x),
            .answer => |a| _ = s.answer(view, a),
            .release => |r| s.clicked = s.release(view, r.at, r.slack),
        };
    }

    fn post(s: *Session, view: View, given: tools.Answers, n: usize, final: bool) !void {
        if (s.base == null or s.base.?.rev != view.rev) {
            const b = try job.Base.make(s.gpa, view.sketch, view.rev);
            if (s.base) |old| old.letGo();
            s.base = b;
        }
        const j = try job.Job.init(s.base.?, s.run.tool.?, given, n, final, view.conditions);
        _ = try s.lane.post(j);
    }

    fn stopPreviews(s: *Session) void {
        if (s.aimed != null or s.shown != null or s.lane.busy()) s.lane.cancel();
        s.aimed = null;
        s.unshow();
    }

    fn unshow(s: *Session) void {
        if (s.shown) |*x| x.drop();
        s.shown = null;
    }
};
