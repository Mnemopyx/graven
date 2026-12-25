//! The system's terminal made ready for `Editor`, and put back.

const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;
const windows = builtin.os.tag == .windows;

pub const Terminal = struct {
    in: std.Io.File,
    out: std.Io.File,
    /// As it was.
    was: if (windows) [2]u32 else posix.termios,

    /// Null: not a terminal that can do this.
    pub fn of(in: std.Io.File, out: std.Io.File) ?Terminal {
        if (windows) {
            var was: [2]u32 = undefined;
            if (console.GetConsoleMode(in.handle, &was[0]) == 0) return null;
            if (console.GetConsoleMode(out.handle, &was[1]) == 0) return null;
            return .{ .in = in, .out = out, .was = was };
        }
        const was = posix.tcgetattr(in.handle) catch return null;
        _ = posix.tcgetattr(out.handle) catch return null;
        return .{ .in = in, .out = out, .was = was };
    }

    /// Each key is given as it is pressed, and none shown; Ctrl+C is one of
    /// them. Whether it could be done.
    pub fn ready(t: *const Terminal) bool {
        return t.with(false);
    }

    /// Between lines: Ctrl+C stops the program, and leaves the terminal as
    /// it was. What is typed is not shown, and kept for the next line.
    pub fn busy(t: *const Terminal) bool {
        return t.with(true);
    }

    fn with(t: *const Terminal, stops: bool) bool {
        if (windows) {
            _ = console.SetConsoleCP(console.utf8);
            _ = console.SetConsoleOutputCP(console.utf8);
            return console.SetConsoleMode(t.in.handle, if (stops) t.was[0] else console.keys_as_sequences) != 0 and
                console.SetConsoleMode(t.out.handle, t.was[1] | console.processed | console.reads_sequences) != 0;
        }
        var now = t.was;
        now.iflag.BRKINT = false;
        now.iflag.ICRNL = false;
        now.iflag.INPCK = false;
        now.iflag.ISTRIP = false;
        now.iflag.IXON = false;
        now.cflag.CSIZE = .CS8;
        now.lflag.ECHO = false;
        now.lflag.ICANON = false;
        now.lflag.IEXTEN = false;
        now.lflag.ISIG = stops;
        now.cc[@backingInt(posix.V.MIN)] = 1;
        now.cc[@backingInt(posix.V.TIME)] = 0;
        if (stops) {
            stopped = t.*;
            posix.sigaction(.INT, &.{ .handler = .{ .handler = stop }, .mask = posix.sigemptyset(), .flags = posix.SA.RESETHAND }, null);
        }
        // What was typed meanwhile is kept.
        posix.tcsetattr(t.in.handle, .DRAIN, now) catch return false;
        return true;
    }

    /// For `stop`, which is given nothing.
    var stopped: Terminal = undefined;

    fn stop(signal: posix.SIG) callconv(.c) void {
        stopped.back();
        // Now with what it does by itself.
        posix.raise(signal) catch {};
    }

    /// As it was, at the end.
    pub fn back(t: *const Terminal) void {
        if (windows) {
            _ = console.SetConsoleMode(t.in.handle, t.was[0]);
            // Left as it reads sequences: what is shown between is text.
            return;
        }
        posix.tcsetattr(t.in.handle, .DRAIN, t.was) catch {};
    }

    /// How many columns it has now.
    pub fn width(t: *const Terminal) usize {
        if (windows) {
            var info: console.Info = undefined;
            if (console.GetConsoleScreenBufferInfo(t.out.handle, &info) == 0) return 80;
            return @intCast(@max(1, info.right - info.left + 1));
        }
        var size: posix.winsize = undefined;
        if (posix.system.ioctl(t.out.handle, posix.T.IOCGWINSZ, @intFromPtr(&size)) != 0 or size.col == 0) return 80;
        return size.col;
    }
};

const console = struct {
    const Handle = std.os.windows.HANDLE;
    const utf8 = 65001;
    /// ENABLE_VIRTUAL_TERMINAL_INPUT, and none of the others.
    const keys_as_sequences = 0x200;
    /// ENABLE_PROCESSED_OUTPUT, ENABLE_VIRTUAL_TERMINAL_PROCESSING.
    const processed = 1;
    const reads_sequences = 4;
    /// CONSOLE_SCREEN_BUFFER_INFO.
    const Info = extern struct { size: [2]i16, cursor: [2]i16, attributes: u16, left: i16, top: i16, right: i16, bottom: i16, most: [2]i16 };

    extern "kernel32" fn GetConsoleMode(Handle, *u32) callconv(.winapi) c_int;
    extern "kernel32" fn SetConsoleMode(Handle, u32) callconv(.winapi) c_int;
    extern "kernel32" fn SetConsoleCP(u32) callconv(.winapi) c_int;
    extern "kernel32" fn SetConsoleOutputCP(u32) callconv(.winapi) c_int;
    extern "kernel32" fn GetConsoleScreenBufferInfo(Handle, *Info) callconv(.winapi) c_int;
};
