//! What a language server must bear: AssemblyScript that is broken in every
//! way. Programs, `---` between them in a file or each a file of its own,
//! are damaged at random and asked about as an editor would. Each is
//! written to a file first, so that one that stops this is there to look at.
//!
//! castle-damage <times each> <seed> <last.ts> <programs…>
//!
//! 0 times: as they are, asked about everywhere.

const std = @import("std");
const castle = @import("graven_castle");
const analysis = castle.analysis;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 5) return error.Usage;
    const times = try std.fmt.parseInt(usize, args[1], 10);
    var random: std.Random.DefaultPrng = .init(try std.fmt.parseInt(u64, args[2], 10));
    const r = random.random();
    const last = args[3];
    var programs: std.ArrayList([]const u8) = .empty;
    for (args[4..]) |path| {
        const text = try std.Io.Dir.cwd().readFileAlloc(io, path, init.arena.allocator(), .unlimited);
        var it = std.mem.splitSequence(u8, text, "\n---\n");
        while (it.next()) |one| try programs.append(init.arena.allocator(), one);
    }
    var shelf: analysis.Shelf = .{};
    defer shelf.deinit(gpa);
    // As they are, to look at one that stopped this.
    if (times == 0) for (programs.items) |whole| {
        for (0..whole.len + 1) |at| try ask(gpa, &shelf, whole, @intCast(at));
    };
    var asked: usize = 0;
    var items: usize = 0;
    var slowest: i96 = 0;
    var all: i96 = 0;
    for (programs.items, 0..) |whole, n| for (0..times) |_| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const a = arena.allocator();
        const source = try damaged(a, r, whole, programs.items);
        const at: u32 = @intCast(r.uintAtMost(usize, source.len));
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = last, .data = source });
        const from = std.Io.Timestamp.now(io, .awake);
        try ask(gpa, &shelf, source, at);
        const mended = try analysis.mended(gpa, a, source, at);
        if (mended == .text) {
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = last, .data = mended.text });
            const x = try analysis.Analysis.make(gpa, mended.text, .{ .shelf = &shelf });
            defer x.deinit();
            items += (try x.complete(x.file, at)).len;
            _ = try x.call(x.file, at);
        }
        const took = from.durationTo(std.Io.Timestamp.now(io, .awake)).nanoseconds;
        asked += 1;
        all += took;
        if (took > slowest) {
            slowest = took;
            std.debug.print("program {d}: {d} ms\n", .{ n, @divTrunc(took, std.time.ns_per_ms) });
        }
    };
    std.debug.print("{d} programs, {d} names offered, {d} us each\n", .{ asked, items, @divTrunc(all, @as(i96, @intCast(@max(1, asked))) * 1000) });
}

fn ask(gpa: std.mem.Allocator, shelf: *analysis.Shelf, source: []const u8, at: u32) !void {
    const x = try analysis.Analysis.make(gpa, source, .{ .shelf = shelf });
    defer x.deinit();
    for (x.problems()) |p| {
        if (p.at.end < p.at.start) return error.Backwards;
    }
    _ = try x.outline(x.file);
    _ = try x.hover(x.file, at);
    _ = try x.call(x.file, at);
    for (try x.uses(x.file)) |u| {
        _ = try x.hover(x.file, u.node.range.start);
    }
}

fn damaged(a: std.mem.Allocator, r: std.Random, whole: []const u8, others: []const []const u8) ![]const u8 {
    var text: []const u8 = whole;
    for (0..r.uintAtMost(usize, 3)) |_| {
        if (text.len == 0) break;
        const i = r.uintLessThan(usize, text.len);
        const j = @min(text.len, i + r.uintLessThan(usize, 12));
        const other = others[r.uintLessThan(usize, others.len)];
        const k = r.uintAtMost(usize, other.len);
        const words = [_][]const u8{ "", "", ".", "(", ")", "{", "}", "<", ">", ";", ",", "x", "this", "super", "class", "T", "extends", "[", "]", "=", " => ", "static ", "new ", "null", "1", "import ", "\"" };
        const put = if (r.uintLessThan(u8, 4) == 0) other[k..@min(other.len, k + r.uintLessThan(usize, 30))] else words[r.uintLessThan(usize, words.len)];
        text = try std.mem.concat(a, u8, &.{ text[0..i], put, text[j..] });
    }
    return text;
}
