//! What cells hold and formulas work with: values, the references that
//! name cells, and the interface formulas reach them through (`Provider`:
//! `cells/refs.zig` over the sheets' grids). They came from zliveval, the
//! evaluator Castle replaced (2026-12-23).

const std = @import("std");
const Allocator = std.mem.Allocator;

/// A reference to something a provider holds (Mnemopyx, 2026-12-12: a
/// sheet's cell, a range, a whole row or column): the provider gives it
/// meaning. A reference names the thing, never its position, so it stays
/// valid while the thing moves.
pub const Ref = enum(u64) { _ };

/// How a reference was written: which parts stay put when a formula is
/// copied (`$`). Only copying and printing read them. A range's second
/// corner has its own.
pub const RefFlags = packed struct(u8) {
    abs_col: bool = false,
    abs_row: bool = false,
    abs_col2: bool = false,
    abs_row2: bool = false,
    /// Written by names (a sheet's row and column names), not an address:
    /// printed by the names it has now.
    named: bool = false,
    _: u3 = 0,
};

/// A range's shape now: its first cell, its rows and columns.
pub const Extent = struct { origin: Ref, rows: u32, cols: u32 };

/// What gives references meaning (Mnemopyx, 2026-12-12): formulas parse
/// and print references through it, read the values of what they name,
/// expand ranges and step by position, and know nothing of grids.
pub const Provider = struct {
    ctx: *anyopaque,
    vt: *const VTable,

    /// A reference found at the start of some text: how many bytes it took
    /// and how it was written.
    pub const Found = struct { ref: Ref, len: usize, flags: RefFlags = .{} };

    pub const VTable = struct {
        /// The reference the text at the start of `s` names (the longest
        /// that does), or null: not a reference.
        resolve: *const fn (ctx: *anyopaque, s: []const u8) ?Found,
        /// A reference's text now (its current address or name).
        print: *const fn (ctx: *anyopaque, r: Ref, f: RefFlags, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void,
        /// The value it holds now (text borrowed for the call). A reference
        /// to something gone: `#REF!`.
        read: *const fn (ctx: *anyopaque, r: Ref) Value,
        /// Whether it is a range (several cells, or a whole row or column).
        isRange: *const fn (ctx: *anyopaque, r: Ref) bool,
        /// A range's shape now (a single cell: itself, 1 × 1); null: gone.
        extent: *const fn (ctx: *anyopaque, r: Ref) ?Extent,
        /// The cells a range covers now, row by row, appended to `out`
        /// (cells with nothing in them may be left out).
        items: *const fn (ctx: *anyopaque, r: Ref, out: *std.ArrayList(Ref), gpa: Allocator) Allocator.Error!void,
        /// The cell `rows` down and `cols` across from `r`, by position now
        /// (made if need be); null: off the grid.
        step: *const fn (ctx: *anyopaque, r: Ref, rows: i64, cols: i64) ?Ref,
        /// The unit the value it holds is shown in (a formula's that keeps
        /// one), if any.
        unitOf: ?*const fn (ctx: *anyopaque, r: Ref) ?LitUnit = null,
    };

    pub fn resolve(p: Provider, s: []const u8) ?Found {
        return p.vt.resolve(p.ctx, s);
    }
    pub fn print(p: Provider, r: Ref, f: RefFlags, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void {
        return p.vt.print(p.ctx, r, f, out, gpa);
    }
    pub fn read(p: Provider, r: Ref) Value {
        return p.vt.read(p.ctx, r);
    }
    pub fn isRange(p: Provider, r: Ref) bool {
        return p.vt.isRange(p.ctx, r);
    }
    pub fn extent(p: Provider, r: Ref) ?Extent {
        return p.vt.extent(p.ctx, r);
    }
    pub fn items(p: Provider, r: Ref, out: *std.ArrayList(Ref), gpa: Allocator) Allocator.Error!void {
        return p.vt.items(p.ctx, r, out, gpa);
    }
    pub fn step(p: Provider, r: Ref, rows: i64, cols: i64) ?Ref {
        return p.vt.step(p.ctx, r, rows, cols);
    }
    pub fn unitOf(p: Provider, r: Ref) ?LitUnit {
        const f = p.vt.unitOf orelse return null;
        return f(p.ctx, r);
    }
};

/// A unit written after a number in formula text (`2in`, `30°`,
/// Mnemopyx 2026-12-21: values keep the unit they were given, for
/// display; the arithmetic stays in working units, mm and degrees).
pub const LitUnit = struct {
    /// How the host writes it (the host's, static).
    symbol: []const u8,
    /// One of it in working units (mm, degrees).
    base: f64,
    /// An angle's unit (else a length's).
    angle: bool = false,
};

/// Error values, passed on like any other value.
pub const ErrorValue = enum(u8) {
    /// A division (or remainder) by zero, an average of nothing: `#DIV/0!`.
    div0,
    /// An operand of the wrong kind (text that is not a number, a length
    /// plus an angle found at run time): `#VALUE!`.
    value,
    /// A result that is not a finite number (a square root of a negative,
    /// an overflow): `#NUM!`.
    num,
    /// A reference to a cell that is gone (deleted), or a lookup that
    /// lands off the grid or outside its range: `#REF!`.
    ref,
    /// An array element past the end of a shorter array it was paired
    /// with (broadcasting, as a spreadsheet does): `#N/A`.
    na,

    pub fn label(e: ErrorValue) []const u8 {
        return switch (e) {
            .div0 => "#DIV/0!",
            .value => "#VALUE!",
            .num => "#NUM!",
            .ref => "#REF!",
            .na => "#N/A",
        };
    }
};

/// A value read out of a program (text borrowed from the program).
pub const Value = union(enum) {
    num: f64,
    len: f64,
    ang: f64,
    bool: bool,
    text: []const u8,
    err: ErrorValue,

    /// The number it holds (a number, a length or an angle), if any.
    pub fn number(v: Value) ?f64 {
        return switch (v) {
            .num, .len, .ang => |x| x,
            else => null,
        };
    }
};

/// An array standing alone: `rows` × `cols` values, by rows.
pub const Spilled = struct {
    rows: u32,
    cols: u32,
    v: []const Value,

    /// Element (r, c) (null: outside it).
    pub fn at(x: Spilled, r: usize, c: usize) ?Value {
        if (r >= x.rows or c >= x.cols) return null;
        return x.v[r * x.cols + c];
    }
};
