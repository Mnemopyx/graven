//! Fields that change nothing while they are typed in (the owner's rule,
//! 2026-11-20). An edit begins when a field takes the keyboard; what is
//! typed stays the field's own. Enter, or the keyboard leaving the field,
//! offers the text: complete and valid, the caller takes it (one undo
//! step); otherwise the field goes back to what it held when the edit
//! began. Esc goes back too, and leaves the field.
//!
//! A press elsewhere while a field holds an unaccepted edit could change
//! what the panes show (a node chosen in the Browser, an object on the
//! canvas) before the field is drawn again, and the edit would be lost. So
//! `beginFrame` sees such a press first: the frame becomes the field's
//! last (the keyboard leaves it, it offers its text), and the press is
//! held back and given again the next frame, to whatever it was for.

const std = @import("std");
const dvui = @import("dvui");
const redraw = @import("redraw.zig");
const menus = @import("menus.zig");
const units = @import("graven_layout").units;
const gunits = @import("graven_layout").gom_units;

/// Called when a field offers its text, before the caller takes it: the
/// app starts a new undo step for it.
pub var on_accept: ?*const fn () void = null;

/// The unit the label of the field about to be drawn names (set with the
/// label, taken by the next number field): every field so labelled reads
/// typed units through `units`, the same way.
pub var label_unit: ?units.Unit = null;
/// The field drawn next counts in its owner's `u` (its label ends ", u").
pub var label_u: bool = false;

/// The id of the field about to be drawn (the app sets it with the
/// field's row; see main.zig, "Element ids").
pub var current_id: []const u8 = "";

/// Text a script gives the field with id `id`, as if typed and accepted
/// there; taken (or refused, as typing would be) when that field is next
/// drawn.
pub var script: ?struct { id: []const u8, text: []const u8 } = null;
var script_buf: [512]u8 = undefined;
var script_id_buf: [160]u8 = undefined;
/// Whether the last scripted text was refused by its field.
pub var script_refused = false;

/// Asks for `text` to be given to the field with id `id`.
pub fn setScripted(id: []const u8, text: []const u8) void {
    const n = @min(text.len, script_buf.len);
    @memcpy(script_buf[0..n], text[0..n]);
    const k = @min(id.len, script_id_buf.len);
    @memcpy(script_id_buf[0..k], id[0..k]);
    script = .{ .id = script_id_buf[0..k], .text = script_buf[0..n] };
    script_refused = false;
}

/// The field being edited, as last drawn.
var editing: ?struct {
    id: dvui.Id,
    subwindow: dvui.Id,
    rect: dvui.Rect.Physical,
    /// Its text differs from where the edit began.
    dirty: bool,
} = null;

/// The field that took a script's text last.
var last_offered: ?dvui.Id = null;

/// Button events held back a frame, in order.
const Held = struct { button: dvui.enums.Button, action: dvui.Event.Mouse.Action };
var held: [16]Held = undefined;
var held_n: usize = 0;

/// Call at the start of each frame, before any widget.
pub fn beginFrame() void {
    const cw = dvui.currentWindow();
    if (held_n > 0) {
        // What was held back, then this frame's own buttons after it, so
        // a release never comes before its press.
        var later: [16]Held = undefined;
        var later_n: usize = 0;
        for (dvui.events()) |*e| {
            if (e.handled or e.evt != .mouse) continue;
            switch (e.evt.mouse.action) {
                .press, .release => {
                    if (later_n < later.len) {
                        later[later_n] = .{ .button = e.evt.mouse.button, .action = e.evt.mouse.action };
                        later_n += 1;
                    }
                    e.handled = true;
                },
                .focus => e.handled = true,
                else => {},
            }
        }
        for (held[0..held_n]) |h| _ = cw.addEventMouseButton(h.button, h.action) catch {};
        for (later[0..later_n]) |h| _ = cw.addEventMouseButton(h.button, h.action) catch {};
        held_n = 0;
        return;
    }
    const ed = editing orelse return;
    if (!ed.dirty) return;
    var outside = false;
    for (dvui.events()) |e| {
        if (e.handled or e.evt != .mouse) continue;
        if (e.evt.mouse.action == .press and !ed.rect.contains(e.evt.mouse.p)) outside = true;
    }
    if (!outside) return;
    for (dvui.events()) |*e| {
        if (e.handled or e.evt != .mouse) continue;
        switch (e.evt.mouse.action) {
            .press, .release => {
                if (held_n < held.len) {
                    held[held_n] = .{ .button = e.evt.mouse.button, .action = e.evt.mouse.action };
                    held_n += 1;
                }
                e.handled = true;
            },
            .focus => e.handled = true,
            else => {},
        }
    }
    // The keyboard leaves the field: drawn this frame, it offers its text.
    dvui.focusWidget(null, ed.subwindow, null);
    redraw.ask();
}

/// Keeps text entry `te` to the rule: while it is not being edited it
/// shows `value`; returns the text it offers (Enter, or the keyboard
/// leaving it) when that differs from where the edit began, for the
/// caller to take or `reject`.
pub fn accept(te: *dvui.TextEntryWidget, value: []const u8) ?[]const u8 {
    const id = te.data().id;
    // A script's text, as if typed and accepted here.
    if (script) |sc| if (std.mem.eql(u8, sc.id, current_id)) {
        script = null;
        dvui.dataSet(null, id, "editing", false);
        dvui.dataSetSlice(null, id, "orig", value);
        te.textSet(sc.text, false);
        redraw.ask();
        if (std.mem.eql(u8, sc.text, value)) return null;
        const out = dvui.currentWindow().arena().dupe(u8, sc.text) catch return null;
        if (on_accept) |f| f();
        // Refused, the field goes back (`reject`) and says so.
        last_offered = id;
        return out;
    };
    const focused = dvui.focusedWidgetId() == id;
    const was = dvui.dataGet(null, id, "editing", bool) orelse false;
    if (focused and !was) {
        dvui.dataSet(null, id, "editing", true);
        dvui.dataSetSlice(null, id, "orig", value);
    }
    const orig: []const u8 = dvui.dataGetSlice(null, id, "orig", []u8) orelse value;
    if (focused) {
        for (dvui.events()) |*e| {
            if (e.handled or e.evt != .key) continue;
            if (e.evt.key.code != .escape or e.evt.key.action != .down) continue;
            if (!dvui.eventMatchSimple(e, te.data())) continue;
            // Back to how it was, and out of the field.
            e.handle(@src(), te.data());
            te.textSet(orig, false);
            dvui.dataSet(null, id, "editing", false);
            editing = null;
            dvui.focusWidget(null, null, null);
            return null;
        }
        const text = te.textGet();
        editing = .{ .id = id, .subwindow = dvui.subwindowCurrentId(), .rect = te.data().borderRectScale().r, .dirty = !std.mem.eql(u8, text, orig) };
        if (te.enter_pressed and !std.mem.eql(u8, text, orig)) {
            const out = dvui.currentWindow().arena().dupe(u8, text) catch return null;
            // The next edit begins from what was offered.
            dvui.dataSetSlice(null, id, "orig", out);
            if (on_accept) |f| f();
            return out;
        }
        return null;
    }
    if (was) {
        dvui.dataSet(null, id, "editing", false);
        if (editing) |ed| if (ed.id == id) {
            editing = null;
        };
        const text = te.textGet();
        if (!std.mem.eql(u8, text, orig)) {
            const out = dvui.currentWindow().arena().dupe(u8, text) catch return null;
            if (on_accept) |f| f();
            return out;
        }
    }
    // Not being edited: it shows the value (an undo, another field's
    // change, a value refused last frame).
    if (!std.mem.eql(u8, te.textGet(), value)) te.textSet(value, false);
    return null;
}

/// The text offered is not taken: the field goes back to where its edit
/// began (while it still has the keyboard; else it shows the value again
/// by itself).
pub fn reject(te: *dvui.TextEntryWidget) void {
    const id = te.data().id;
    if (last_offered) |lo| if (lo == id) {
        script_refused = true;
    };
    if (dvui.dataGetSlice(null, id, "orig", []u8)) |orig| te.textSet(orig, false);
}

/// A number field: returns a new value, accepted and within `min` and
/// `max`; anything else typed goes back.
pub fn numberField(src: std.builtin.SourceLocation, comptime T: type, value: T, min: T, max: T, opts: dvui.Options) ?T {
    // Labelled with a unit: any unit of its kind, through `units`.
    const lu = label_unit;
    const in_u = label_u;
    label_unit = null;
    label_u = false;
    if (lu == null and !in_u) measure_id = null;
    if (lu != null or in_u) {
        const v = unitNumberField(src, @floatCast(value), @floatCast(min), @floatCast(max), lu, opts) orelse return null;
        return @floatCast(v);
    }
    var buf: [64]u8 = undefined;
    const shown = std.fmt.bufPrint(&buf, "{d}", .{value}) catch "";
    var te = dvui.textEntry(src, .{ .text_initial = shown }, opts);
    defer te.deinit();
    const text = accept(te, shown) orelse return null;
    const read = units.read(text, @floatCast(value), null, min < 0) orelse {
        reject(te);
        return null;
    };
    const v: T = @floatCast(read.v);
    if (!(v >= min and v <= max)) {
        reject(te);
        return null;
    }
    if (v == value) return null;
    return v;
}

/// Measurements' own units (the owner, 2026-11-26: every measurement
/// carries its unit; a pop-up beside the value shows it, and picking
/// another converts the value). The app keeps them in the document: `get`
/// says which unit measurement `id` is shown in (null: its label's), `set`
/// keeps one picked from the pop-up or typed after a number.
/// The part's length unit (its Units: mm, in or mil), which a length
/// stored as a plain number (a position, an origin) is shown in, and
/// setting it from such a field's pop-up (Mnemopyx 2026-12-20: what was
/// kept per field went; a stored measurement keeps its own unit).
pub var part_length: ?*const fn () units.Unit = null;
pub var set_part_length: ?*const fn (units.Unit) void = null;


/// The measure defaults new measurements take (Settings, Default units;
/// Mnemopyx 2026-12-21), kept in the layout library (`measure.fresh`).
const measure_ = @import("graven_layout").model.measure;

/// The angle units Settings offers as the default, and a plain angle's
/// pop-up lists.
pub const angle_choices = [_]struct { unit: units.Unit, label: []const u8 }{
    .{ .unit = gunits.deg, .label = "Degrees, °" },
    .{ .unit = gunits.rad, .label = "Radians, rad" },
    .{ .unit = gunits.pirad, .label = "Multiples of π, π rad" },
    .{ .unit = gunits.mrad, .label = "Milliradians, mrad" },
};

/// The shown space's angle unit, which a plain angle (in degrees) is
/// shown in, and setting it from such a field's pop-up.
pub var space_angle: ?*const fn () units.Unit = null;
pub var set_space_angle: ?*const fn (units.Unit) void = null;

/// The id of the measurement about to be drawn (set with its label, by
/// `propName`, taken by the next number field): it gets a unit pop-up.
pub var measure_id: ?[]const u8 = null;

/// The size of a `u` (mm) for the measurements drawn now, where what they
/// belong to has one (a tile's prototype); null elsewhere.
pub var u_mm: ?f64 = null;

/// A unit a script picks in measurement `id`'s pop-up, as if chosen there.
pub var script_unit: ?struct { id: []const u8, unit: units.Unit } = null;
var script_unit_id: [160]u8 = undefined;

/// Asks for measurement `id` to be shown in the unit written `symbol`;
/// false when no unit is written so.
pub fn setScriptedUnit(id: []const u8, symbol: []const u8) bool {
    const u = units.bySymbol(symbol) orelse return false;
    if (u == units.percent) return false;
    const k = @min(id.len, script_unit_id.len);
    @memcpy(script_unit_id[0..k], id[0..k]);
    script_unit = .{ .id = script_unit_id[0..k], .unit = u };
    return true;
}

/// How a unit reads in its pop-up.
pub fn unitLabel(u: units.Unit) []const u8 {
    return measureLabel(u);
}

/// A value as a field shows it: six significant digits (at most nine
/// decimals), trailing zeros dropped (25.4 mm in inches is 1, not
/// 0.99999999999; 17.1106 %, not 17.110640914).
pub fn formatValue(buf: []u8, v: f64) []const u8 {
    const mag: i32 = if (v == 0) 0 else @intFromFloat(@floor(std.math.log10(@abs(v))));
    const decimals: usize = @intCast(std.math.clamp(5 - mag, 0, 9));
    var t = std.fmt.bufPrint(buf, "{d:.[1]}", .{ v, decimals }) catch return "?";
    if (std.mem.indexOfScalar(u8, t, '.') != null) {
        while (t[t.len - 1] == '0') t = t[0 .. t.len - 1];
        if (t[t.len - 1] == '.') t = t[0 .. t.len - 1];
    }
    if (std.mem.eql(u8, t, "-0")) t = t[1..];
    return t;
}

/// A measurement's field and its unit pop-up drawn as one control: the
/// field's right side square and flush against the unit, a segment on
/// the right with the field's border (the visual restyle, 2026-12-05).
fn unitJoined(o: dvui.Options) dvui.Options {
    var r = o;
    const m = o.margin orelse dvui.TextEntryWidget.defaults.margin.?;
    r.margin = .{ .x = m.x, .y = m.y, .w = 0, .h = m.h };
    r.corners = .{ .tl = .default, .bl = .default };
    return r;
}
const unit_segment_margin: dvui.Rect = .{ .x = 0, .y = 4, .w = 4, .h = 4 };

/// What `text` typed over `value` (in the field's own unit, one of it
/// `own_base` in working units) makes it, in the field's unit: read in
/// the unit `shown` (null: in u, where a length may still be typed).
fn typedValue(text: []const u8, value: f64, own_base: f64, shown: ?units.Unit, negative: bool) ?f64 {
    if (shown == null) if (units.read(text, value, null, negative)) |t| return t.v;
    if (shown == null and u_mm == null) return null;
    const su = shown orelse units.mm;
    const t = units.read(text, value * own_base / units.base(su), su, negative) orelse return null;
    return t.v * units.base(t.unit.?) / own_base;
}

/// A number field in `unit` (the unit its label names): the one path for
/// measurements in Properties. Labelled by `propName` (`measure_id`), it
/// shows its value in the measurement's own unit, with a pop-up of the
/// units of its kind beside it; picking one converts what it shows (the
/// value is unchanged). It takes any unit of that kind typed after the
/// number ("1in" in a mm field), which becomes its unit, and what
/// `units.read` reads ("+2pt", "120%"). A bare number is in its unit. `u` (a layout's unit) is
/// offered where `u_mm` is known. Returns the new value in `unit`, within
/// `min` and `max`.
pub fn unitNumberField(src: std.builtin.SourceLocation, value: f64, min: f64, max: f64, unit: ?units.Unit, opts: dvui.Options) ?f64 {
    const mid = measure_id;
    measure_id = null;
    // A field in u (unit null) counts lengths in its owner's u.
    const in_u = unit == null;
    const own = unit orelse units.mm;
    // One of the field's own unit in working units (mm, degrees); a u
    // field with no u size counts in u alone.
    const own_base: f64 = if (in_u) (u_mm orelse 1) else units.base(own);
    const base_value = value * own_base;
    // The unit it is shown in: a plain length (in mm) in the part's
    // units; anything else in its label's (null: in u).
    const plain_length = !in_u and own == units.mm;
    // A plain angle (in degrees): in the default angle unit (Settings).
    const plain_angle = !in_u and own == units.deg;
    var shown_unit: ?units.Unit = unit;
    if (plain_length) if (part_length) |get| {
        shown_unit = get();
    };
    if (plain_angle) if (space_angle) |get| {
        shown_unit = get();
    };
    // A script's pick, as if from the pop-up.
    if (mid) |id| if (script_unit) |sc| if (std.mem.eql(u8, sc.id, id)) {
        script_unit = null;
        if (plain_length and units.dimensionOf(sc.unit) == .length) {
            if (set_part_length) |set| set(sc.unit);
            shown_unit = sc.unit;
        }
    };
    const shown_value = if (shown_unit) |su| base_value / units.base(su) else value;
    var buf: [64]u8 = undefined;
    // π radians shown as π/2, 3π/4 (typed so too).
    const shown = if (shown_unit != null and shown_unit.? == gunits.pirad) gunits.Quantity.of(shown_value, gunits.pirad).format(&buf) else formatValue(&buf, shown_value);
    // Room for its pop-up beside it: narrower than a text entry's own
    // least width.
    var te_opts = opts;
    if (mid != null and te_opts.min_size_content == null) te_opts.min_size_content = dvui.TextEntryWidget.defaults.min_sizeM(6, 1).min_size_content;
    if (mid != null) te_opts = unitJoined(te_opts);
    var te = dvui.textEntry(src, .{ .text_initial = shown }, te_opts);
    const typed = accept(te, shown);
    var out: ?f64 = null;
    if (typed) |text| blk: {
        const v = typedValue(text, value, own_base, shown_unit, min < 0) orelse {
            reject(te);
            break :blk;
        };
        if (!(v >= min and v <= max)) {
            reject(te);
            break :blk;
        }
        if (v != value) out = v;
    }
    te.deinit();
    // The pop-up: the part's lengths for a plain length; else its unit
    // (u for a field in u).
    if (mid) |id| {
        var entries: [length_choices.len + 2][]const u8 = undefined;
        var which: [length_choices.len + 2]?units.Unit = undefined;
        var n: usize = 0;
        var choice: usize = 0;
        var angles: [angle_choices.len]units.Unit = undefined;
        for (angle_choices, &angles) |c, *x| x.* = c.unit;
        var offered_buf: [length_choices.len + 1]units.Unit = undefined;
        const listed: []const units.Unit = if (plain_length) withUnit(lengthsOffered(&offered_buf), shown_unit) else if (plain_angle) &angles else if (in_u) &.{} else &.{own};
        for (listed) |u| {
            if (u == shown_unit) choice = n;
            entries[n] = unitLabel(u);
            which[n] = u;
            n += 1;
        }
        if (in_u) {
            entries[n] = "u";
            which[n] = null;
            n += 1;
        }
        var tag_buf: [200]u8 = undefined;
        const tag = std.fmt.bufPrint(&tag_buf, "{s}:unit", .{id}) catch id;
        const tag_a = dvui.currentWindow().arena().dupe(u8, tag) catch tag;
        if (menus.dropdown(@src(), entries[0..n], &choice, .{
            .id_extra = opts.id_extra,
            .tag = tag_a,
            .min_size_content = .{ .w = 58 },
            .max_size_content = .{ .w = 58, .h = 1000 },
            .gravity_y = 0.5,
            .margin = unit_segment_margin,
            .corners = .{ .tr = .default, .br = .default },
            .border = .{ .y = 1, .w = 1, .h = 1 },
            // As tall as the field it ends (its arrow stands taller than
            // the field's text).
            .padding = .{ .x = 6, .y = 4, .w = 6, .h = 4 },
        })) {
            if (which[choice]) |u| if (u != shown_unit) {
                if (plain_length) if (set_part_length) |set| set(u);
                if (plain_angle) if (set_space_angle) |set| set(u);
            };
        }
    }
    return out;
}

/// A measurement stored in the unit it was given (gom4z's `Measure`:
/// `Length`, `Angle` …, Mnemopyx 2026-12-20): the number in the field,
/// its unit in a pop-up beside it. Typed with a unit ("0.1in", "1.6 mm",
/// "60 mil", "0.5 rad") it takes that unit; a bare number is in its
/// current unit; a unit of another kind is refused. Picking a unit
/// converts the value into it (the same size). `min` and `max` bound it
/// in Graven's working unit (mm, degrees). The pop-up's id is
/// `measure_id`'s with `:unit`.
/// What `text` typed in a measurement holding `value` makes it
/// (`units.read`): a unit typed is its unit from then on.
fn measureText(comptime M: type, text: []const u8, value: M, negative: bool) ?M {
    const t = units.read(text, value.v, value.unit, negative) orelse return null;
    return .{ .v = t.v, .unit = t.unit.? };
}

/// A unit as a measure's pop-up names it: its symbol, π radians spaced.
fn measureLabel(x: gunits.Unit) []const u8 {
    return if (x == gunits.pirad) "π rad" else x.symbol();
}

pub fn measureField(src: std.builtin.SourceLocation, comptime M: type, value: M, min: f64, max: f64, opts: dvui.Options) ?M {
    const mid = measure_id;
    measure_id = null;
    label_unit = null;
    const work = gunits.bareUnit(M.interface);
    var buf: [64]u8 = undefined;
    // π radians are shown as π/2, 3π/4 (typed so too).
    const shown = if (value.unit == gunits.pirad) value.quantity().format(&buf) else formatValue(&buf, value.v);
    var te_opts = opts;
    if (mid != null and te_opts.min_size_content == null) te_opts.min_size_content = dvui.TextEntryWidget.defaults.min_sizeM(6, 1).min_size_content;
    if (mid != null) te_opts = unitJoined(te_opts);
    var te = dvui.textEntry(src, .{ .text_initial = shown }, te_opts);
    var out: ?M = null;
    if (accept(te, shown)) |text| blk: {
        const nl = measureText(M, text, value, min < 0) orelse {
            reject(te);
            break :blk;
        };
        const v = nl.in(work) catch {
            reject(te);
            break :blk;
        };
        if (!(v >= min and v <= max)) {
            reject(te);
            break :blk;
        }
        if (nl.v != value.v or nl.unit != value.unit) out = nl;
    }
    te.deinit();
    if (mid) |id| {
        // The units of its kind a pop-up offers, then one it holds that
        // the list lacks (typed: "1 yd", "2 hh").
        const angle_units = [_]gunits.Unit{ gunits.deg, gunits.rad, gunits.pirad, gunits.mrad };
        var listed: [16]gunits.Unit = undefined;
        const offered: []const gunits.Unit = switch (M.interface) {
            .length => lengthsOffered(&listed),
            .angle => &angle_units,
            else => gunits.unitsOf(M.interface, &listed),
        };
        var entries: [17][]const u8 = undefined;
        var which: [17]gunits.Unit = undefined;
        var n: usize = 0;
        var choice: usize = 0;
        for (offered[0..@min(offered.len, 16)]) |x| {
            entries[n] = measureLabel(x);
            which[n] = x;
            n += 1;
        }
        for (which[0..n], 0..) |x, k| {
            if (x == value.unit) {
                choice = k;
                break;
            }
        } else {
            entries[n] = measureLabel(value.unit);
            which[n] = value.unit;
            choice = n;
            n += 1;
        }
        // A script's pick, as if from the pop-up.
        var picked: ?gunits.Unit = null;
        if (script_unit) |sc| if (std.mem.eql(u8, sc.id, id)) {
            script_unit = null;
            picked = gunits.bySymbol(sc.unit.symbol()) catch null;
        };
        var tag_buf: [200]u8 = undefined;
        const tag = std.fmt.bufPrint(&tag_buf, "{s}:unit", .{id}) catch id;
        const tag_a = dvui.currentWindow().arena().dupe(u8, tag) catch tag;
        if (menus.dropdown(@src(), entries[0..n], &choice, .{
            .id_extra = opts.id_extra,
            .tag = tag_a,
            .min_size_content = .{ .w = 58 },
            .max_size_content = .{ .w = 58, .h = 1000 },
            .gravity_y = 0.5,
            .margin = unit_segment_margin,
            .corners = .{ .tr = .default, .br = .default },
            .border = .{ .y = 1, .w = 1, .h = 1 },
            .padding = .{ .x = 6, .y = 4, .w = 6, .h = 4 },
        })) picked = which[choice];
        if (picked) |x| if (x != value.unit and out == null) {
            if (value.quantity().convert(x)) |q| {
                // Rounded off where the conversion leaves dust.
                out = .{ .v = @round(q.v * 1e9) / 1e9, .unit = x };
            } else |_| {}
        };
    }
    return out;
}

/// A length's field (`measureField` for `Length`).
/// A length unit the unit pop-ups may offer, and whether they do
/// (Mnemopyx 2026-12-20: chosen in Settings, General, by checkboxes;
/// preference `units.lengths`, the units' names).
pub const LengthChoice = struct { unit: gunits.Unit, label: []const u8, on: bool };

pub var length_choices = [_]LengthChoice{
    .{ .unit = gunits.mm, .label = "Millimetres, mm", .on = true },
    .{ .unit = gunits.cm, .label = "Centimetres, cm", .on = true },
    .{ .unit = gunits.m, .label = "Metres, m", .on = true },
    .{ .unit = gunits.km, .label = "Kilometres, km", .on = false },
    .{ .unit = gunits.um, .label = "Micrometres, µm", .on = true },
    .{ .unit = gunits.inch, .label = "Inches, in", .on = true },
    .{ .unit = gunits.ft, .label = "Feet, ft", .on = true },
    .{ .unit = gunits.yd, .label = "Yards, yd", .on = false },
    .{ .unit = gunits.mi, .label = "Miles, mi", .on = false },
    .{ .unit = gunits.mil, .label = "Mils, mil", .on = true },
    .{ .unit = gunits.uin, .label = "Microinches, µin", .on = false },
    .{ .unit = gunits.pt, .label = "Points, pt", .on = true },
    .{ .unit = gunits.pc, .label = "Picas, pc", .on = true },
};

/// `list` with `u` at its end when it is not in it (a unit that has been
/// turned off in Settings but is still the one shown). `list` must have
/// room for one more in its buffer.
fn withUnit(list: []const gunits.Unit, u: ?gunits.Unit) []const gunits.Unit {
    const x = u orelse return list;
    if (std.mem.indexOfScalar(gunits.Unit, list, x) != null) return list;
    const out = @constCast(list.ptr)[0 .. list.len + 1];
    out[list.len] = x;
    return out;
}

/// The length units the pop-ups offer, in the order above.
fn lengthsOffered(buf: []gunits.Unit) []const gunits.Unit {
    var n: usize = 0;
    for (length_choices) |c| if (c.on and n < buf.len) {
        buf[n] = c.unit;
        n += 1;
    };
    return buf[0..n];
}

/// The choices as their units' names (the preference's value).
pub fn lengthChoiceNames(a: std.mem.Allocator) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (length_choices) |c| if (c.on) try out.append(a, c.unit.def().name);
    return out.items;
}

/// Sets the choices from the units' names (the preference read).
pub fn setLengthChoices(names: []const []const u8) void {
    for (&length_choices) |*c| {
        c.on = false;
        for (names) |nm| if (std.mem.eql(u8, nm, c.unit.def().name)) {
            c.on = true;
        };
    }
}

pub fn lengthField(src: std.builtin.SourceLocation, value: gunits.Length, min_mm: f64, max_mm: f64, opts: dvui.Options) ?gunits.Length {
    return measureField(src, gunits.Length, value, min_mm, max_mm, opts);
}

/// Whether `T` is a measurement kept with its unit.
pub fn isMeasure(comptime T: type) bool {
    return @typeInfo(T) == .@"struct" and @hasDecl(T, "interface") and @TypeOf(T.interface) == gunits.Iface;
}

/// What a stored quantity's field gives: its quantity, or "auto" (none
/// of its own).
pub const QuantityEdit = union(enum) {
    auto,
    quantity: units.Quantity,
};

/// A measurement stored as typed (a `Quantity`: leading), the same way as
/// `unitNumberField`: its value and sign in the field, its unit in a
/// pop-up beside it (the lengths, and % of its reference), "auto" when it
/// has none. Picking a unit converts it, a relative one staying relative
/// ("+10%" of a 10 pt font becomes "+1" pt); a value typed with a unit
/// takes that unit. `reference` is what a share or a relative value is
/// of (base units). The pop-up's id is `measure_id`'s.
pub fn quantityField(src: std.builtin.SourceLocation, q: ?units.Quantity, default: units.Unit, reference: ?f64, opts: dvui.Options) ?QuantityEdit {
    const mid = measure_id;
    measure_id = null;
    label_unit = null;
    label_u = false;
    var cur = q;
    // A script's pick, as if from the pop-up.
    var picked: ?units.Unit = null;
    if (mid) |id| if (script_unit) |sc| if (std.mem.eql(u8, sc.id, id)) {
        script_unit = null;
        picked = sc.unit;
    };
    var buf: [64]u8 = undefined;
    const shown: []const u8 = if (cur) |c| blk: {
        const sign: []const u8 = if (c.relative and c.value >= 0) "+" else "";
        var vb: [48]u8 = undefined;
        break :blk std.fmt.bufPrint(&buf, "{s}{s}", .{ sign, formatValue(&vb, c.value) }) catch "?";
    } else "auto";
    var te_opts = opts;
    if (mid != null and te_opts.min_size_content == null) te_opts.min_size_content = dvui.TextEntryWidget.defaults.min_sizeM(6, 1).min_size_content;
    if (mid != null) te_opts = unitJoined(te_opts);
    var te = dvui.textEntry(src, .{ .text_initial = shown }, te_opts);
    var out: ?QuantityEdit = null;
    if (accept(te, shown)) |text| blk: {
        const t = std.mem.trim(u8, text, " ");
        if (std.ascii.eqlIgnoreCase(t, "auto")) {
            out = .auto;
            break :blk;
        }
        const nq = units.Quantity.parse(t, if (cur) |c| c.unit else default) orelse {
            reject(te);
            break :blk;
        };
        if (nq.resolve(reference) == null) {
            reject(te);
            break :blk;
        }
        out = .{ .quantity = nq };
    }
    te.deinit();
    if (mid) |id| {
        var listed: [16]gunits.Unit = undefined;
        const angle_units = [_]gunits.Unit{ gunits.deg, gunits.rad, gunits.pirad, gunits.mrad };
        const list: []const units.Unit = if (units.dimensionOf(default) == .angle) &angle_units else lengthsOffered(&listed);
        var entries: [18][]const u8 = undefined;
        var which: [18]units.Unit = undefined;
        var n: usize = 0;
        var choice: usize = 0;
        const now = if (cur) |c| c.unit else default;
        for (list[0..@min(list.len, 16)]) |u| {
            if (u == now) choice = n;
            entries[n] = unitLabel(u);
            which[n] = u;
            n += 1;
        }
        if (reference != null) {
            if (now == units.percent) choice = n;
            entries[n] = "%";
            which[n] = units.percent;
            n += 1;
        }
        var tag_buf: [200]u8 = undefined;
        const tag = std.fmt.bufPrint(&tag_buf, "{s}:unit", .{id}) catch id;
        const tag_a = dvui.currentWindow().arena().dupe(u8, tag) catch tag;
        if (menus.dropdown(@src(), entries[0..n], &choice, .{
            .id_extra = opts.id_extra,
            .tag = tag_a,
            .min_size_content = .{ .w = 58 },
            .max_size_content = .{ .w = 58, .h = 1000 },
            .gravity_y = 0.5,
            .margin = unit_segment_margin,
            .corners = .{ .tr = .default, .br = .default },
            .border = .{ .y = 1, .w = 1, .h = 1 },
            // As tall as the field it ends (its arrow stands taller than
            // the field's text).
            .padding = .{ .x = 6, .y = 4, .w = 6, .h = 4 },
        })) picked = which[choice];
        if (picked) |u| if (cur) |c| if (u != c.unit and out == null) {
            if (convertQuantity(c, u, reference)) |nq| {
                cur = nq;
                out = .{ .quantity = nq };
            }
        };
    }
    return out;
}

/// `q` in unit `to`, the same size (relative stays relative): through
/// base units, a share through its reference.
pub fn convertQuantity(q: units.Quantity, to: units.Unit, reference: ?f64) ?units.Quantity {
    // Its amount (what is added, or all of it) in working units.
    const amount = if (q.unit == units.percent) (reference orelse return null) * q.value / 100 else q.value * units.base(q.unit);
    const v = if (to == units.percent) amount / (reference orelse return null) * 100 else amount / units.base(to);
    // Rounded off where the conversion leaves dust (12 pt is 12, not
    // 11.999999999998).
    const r = @round(v * 1e9) / 1e9;
    return .{ .value = r, .unit = to, .relative = q.relative };
}

/// A number in a prompt or a tool's options, which take it as it stands
/// when their own button or Enter is pressed: `value` (in `unit`) follows
/// what is typed as long as it reads as a number within `min` and `max`.
/// Read as every field's text is; "+2" and shares are of the value it
/// opened with. Returns the entry, for its focus and Enter.
pub fn draftNumber(src: std.builtin.SourceLocation, value: *f64, unit: ?units.Unit, min: f64, max: f64, opts: dvui.Options) struct { id: dvui.Id, enter: bool } {
    label_unit = null;
    label_u = false;
    measure_id = null;
    var buf: [64]u8 = undefined;
    var te = dvui.textEntry(src, .{ .text_initial = formatValue(&buf, value.*) }, opts);
    defer te.deinit();
    const id = te.data().id;
    // What it opened with, and what it was last given from outside.
    const given = dvui.dataGet(null, id, "given", f64) orelse value.*;
    var from = dvui.dataGet(null, id, "from", f64) orelse value.*;
    if (given != value.*) {
        from = value.*;
        te.textSet(formatValue(&buf, value.*), false);
    } else if (units.read(te.textGet(), from, unit, min < 0)) |t| {
        const v = if (unit) |u| t.v * units.base(t.unit.?) / units.base(u) else t.v;
        if (v >= min and v <= max and !std.mem.eql(u8, te.textGet(), formatValue(&buf, value.*))) value.* = v;
    }
    dvui.dataSet(null, id, "from", from);
    dvui.dataSet(null, id, "given", value.*);
    return .{ .id = id, .enter = te.enter_pressed };
}

/// A text field: returns the new text, trimmed, when it is accepted and
/// `valid` takes it; anything else goes back.
pub fn textField(src: std.builtin.SourceLocation, value: []const u8, opts: dvui.Options, init: dvui.TextEntryWidget.InitOptions, comptime valid: fn ([]const u8) bool) ?[]const u8 {
    // Not a measurement: a unit its label named is not for a field after.
    label_unit = null;
    measure_id = null;
    var o = init;
    o.text_initial = value;
    var te = dvui.textEntry(src, o, opts);
    defer te.deinit();
    const typed = accept(te, value) orelse return null;
    const t = std.mem.trim(u8, typed, " ");
    if (!valid(t)) {
        reject(te);
        return null;
    }
    if (std.mem.eql(u8, t, value)) return null;
    return t;
}

/// Any text but empty.
pub fn nonEmpty(t: []const u8) bool {
    return t.len > 0;
}

/// Any text at all, empty included.
pub fn anyText(_: []const u8) bool {
    return true;
}
