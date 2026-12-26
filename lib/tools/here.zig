//! A lane without a thread (`jobs.Lane`'s functions, as the kit uses
//! them): the work is done as it is posted. For a world whose tools have
//! next to nothing to work out, and whose subject is not to be copied for
//! it (`sheet/root.zig`).

const jobs = @import("graven_jobs");

pub fn Here(comptime Work: type) type {
    return struct {
        const Self = @This();
        pub const Done = struct { result: anyerror!Work.Result };

        done: ?Done = null,

        pub fn init(_: *jobs.Host) Self {
            return .{};
        }

        pub fn deinit(l: *Self) void {
            l.cancel();
        }

        /// Does `work`, its own from here on.
        pub fn post(l: *Self, work: Work) !void {
            l.cancel();
            var w = work;
            defer w.deinit();
            l.done = .{ .result = w.run() };
        }

        pub fn take(l: *Self) ?Done {
            defer l.done = null;
            return l.done;
        }

        pub fn cancel(l: *Self) void {
            const d = l.take() orelse return;
            var r = d.result catch return;
            Work.drop(&r);
        }

        pub fn busy(l: *const Self) bool {
            return l.done != null;
        }
    };
}
