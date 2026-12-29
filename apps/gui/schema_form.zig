//! Settings forms made from JSON Schema: an extension's declared
//! operations (`{"operations": [{name, title, description, inputSchema}]}`,
//! an MCP tool's shape) and anything Graven declares the same way, such
//! as sheet cells' output formats (`lib/sheet/formats.json`), shown by
//! the one code (Mnemopyx, 2026-12-14: a format's settings are presented
//! "using the same code and mechanism that extensions use").

const std = @import("std");
const dvui = @import("dvui");
const menus = @import("menus.zig");
const words = @import("words.zig");

/// A declared operation (the high-level interface, the owner 2026-12-06):
/// its name, title and description, and its parameters, from the JSON
/// schema an MCP tool declares as its `inputSchema`.
pub const Operation = struct {
    name: []const u8,
    title: []const u8,
    description: []const u8,
    params: []Param,
    /// The inputs answered on the canvas, in order (`x-graven-ask`: apps/gui/
    /// ext_tools.zig): the operation is then a tool.
    asked: []const Asked = &.{},
};

/// An input answered on the canvas: `ask` says how (a place clicked).
pub const Asked = struct { key: []const u8, title: []const u8, description: []const u8 = "", ask: []const u8 };

/// One of an operation's parameters, as its schema has it, and the value
/// the panel holds for it (a boolean 0 or 1; a choice its index).
pub const Param = struct {
    key: []const u8,
    title: []const u8,
    description: []const u8 = "",
    kind: enum { integer, number, boolean, choice },
    min: f64 = 0,
    max: f64 = 100,
    choices: []const []const u8 = &.{},
    value: f64 = 0,
    /// Its schema's default (where `value` starts).
    default: f64 = 0,
    /// A choice among things the host keeps (`x-graven-pick`: "filament",
    /// a row of a filament sheet), its choices asked of `pick_source`; the
    /// name chosen.
    pick: []const u8 = "",
    picked: [96]u8 = undefined,
    picked_len: usize = 0,
    /// What the host makes of it (`x-graven-role`): "appearance", the
    /// material the result is shown in.
    role: []const u8 = "",
    /// Of a tool: the keys + and - go through its choices
    /// (`x-graven-step`: "size").
    step: []const u8 = "",

    pub fn pickedName(p: *const Param) []const u8 {
        return p.picked[0..p.picked_len];
    }
    pub fn setPicked(p: *Param, name: []const u8) void {
        const n = @min(name.len, p.picked.len);
        @memcpy(p.picked[0..n], name[0..n]);
        p.picked_len = n;
    }
};

/// What the host offers for a pick (`Param.pick`): the names, in order.
pub var pick_source: ?*const fn (kind: []const u8) []const []const u8 = null;

/// A pick's choices asked again, the name chosen kept.
pub fn refreshPick(p: *Param) void {
    if (p.pick.len == 0) return;
    const src = pick_source orelse return;
    p.choices = src(p.pick);
    p.max = @floatFromInt(@max(p.choices.len, 1) - 1);
    p.value = 0;
    for (p.choices, 0..) |ch, k| if (std.mem.eql(u8, ch, p.pickedName())) {
        p.value = @floatFromInt(k);
    };
}

/// `{"operations": [{name, title, description, inputSchema}]}`: the
/// properties of each input schema as parameters (integer, number,
/// boolean, string enum), their defaults as starting values.
pub fn parseOps(a: std.mem.Allocator, text: []const u8) ![]Operation {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, a, text, .{});
    const list = (root.object.get("operations") orelse return error.Schema).array;
    const ops = try a.alloc(Operation, list.items.len);
    for (list.items, ops) |o, *op| {
        const str = struct {
            fn get(v: std.json.Value, key: []const u8, or_else: []const u8) []const u8 {
                if (v != .object) return or_else;
                const s = v.object.get(key) orelse return or_else;
                return if (s == .string) s.string else or_else;
            }
            fn num(v: std.json.Value, key: []const u8) ?f64 {
                const s = v.object.get(key) orelse return null;
                return switch (s) {
                    .integer => |i| @floatFromInt(i),
                    .float => |f| f,
                    .bool => |b| @floatFromInt(@intFromBool(b)),
                    else => null,
                };
            }
        };
        const name = str.get(o, "name", "operation");
        op.* = .{ .name = name, .title = str.get(o, "title", name), .description = str.get(o, "description", ""), .params = &.{} };
        const schema = o.object.get("inputSchema") orelse continue;
        const props = (schema.object.get("properties") orelse continue).object;
        var params: std.ArrayList(Param) = .empty;
        var asked: std.ArrayList(Asked) = .empty;
        var it = props.iterator();
        while (it.next()) |e| {
            const ps = e.value_ptr.*;
            if (ps != .object) continue;
            const ask = str.get(ps, "x-graven-ask", "");
            if (ask.len > 0) {
                try asked.append(a, .{ .key = e.key_ptr.*, .title = str.get(ps, "title", e.key_ptr.*), .description = str.get(ps, "description", ""), .ask = ask });
                continue;
            }
            const ty = str.get(ps, "type", "");
            var p: Param = .{ .key = e.key_ptr.*, .title = str.get(ps, "title", e.key_ptr.*), .description = str.get(ps, "description", ""), .kind = .number, .pick = str.get(ps, "x-graven-pick", ""), .role = str.get(ps, "x-graven-role", ""), .step = str.get(ps, "x-graven-step", "") };
            if (p.pick.len > 0) {
                p.kind = .choice;
                p.setPicked(str.get(ps, "default", ""));
                refreshPick(&p);
                p.default = p.value;
                try params.append(a, p);
                continue;
            }
            if (ps.object.get("enum")) |en| if (en == .array) {
                var names: std.ArrayList([]const u8) = .empty;
                for (en.array.items) |v| if (v == .string) try names.append(a, v.string);
                p.kind = .choice;
                p.choices = names.items;
                p.max = @floatFromInt(@max(names.items.len, 1) - 1);
                const d = str.get(ps, "default", "");
                for (names.items, 0..) |nm, k| if (std.mem.eql(u8, nm, d)) {
                    p.value = @floatFromInt(k);
                };
            };
            if (p.kind != .choice) {
                if (std.mem.eql(u8, ty, "integer")) p.kind = .integer else if (std.mem.eql(u8, ty, "boolean")) p.kind = .boolean else if (!std.mem.eql(u8, ty, "number")) continue;
                p.min = str.num(ps, "minimum") orelse 0;
                p.max = str.num(ps, "maximum") orelse if (p.kind == .boolean) 1 else p.min + 100;
                p.value = str.num(ps, "default") orelse p.min;
            }
            p.default = p.value;
            try params.append(a, p);
        }
        op.params = params.items;
        op.asked = asked.items;
    }
    return ops;
}

/// Operation `op`'s parameters as rows of widgets: whole steps (− and +)
/// for an integer with a short range, a slider for another number, a
/// checkbox, a choice of buttons, a pull-down for a pick. `hooks` may
/// say where each value comes from (a line under its row, with a button
/// to clear it) and offer what fills an empty pick. The parameter
/// changed this frame, if any (`committed` false while a slider drags).
pub fn rows(op: *Operation, hooks: Hooks) ?Change {
    var change: ?Change = null;
    var offer = false;
    defer if (offer) if (hooks.offer) |f| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 3 } });
        defer row.deinit();
        f(hooks.ctx);
    };
    for (op.params, 0..) |*p, pi| {
        var outer = dvui.box(@src(), .{ .dir = .vertical }, .{ .id_extra = pi, .expand = .horizontal, .margin = .{ .y = 3 } });
        defer outer.deinit();
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            if (paramRow(p, hooks.name_width, &offer)) |committed| change = .{ .index = pi, .committed = committed };
            if (p.description.len > 0) dvui.tooltip(@src(), .{ .active_rect = row.data().borderRectScale().r }, "{s}", .{p.description}, .{});
        }
        const origin = if (hooks.origin) |f| f(hooks.ctx, p) else null;
        if (origin) |o| {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            dvui.labelNoFmt(@src(), o.text, .{}, .{ .gravity_y = 0.5, .font = words.font(.small), .color_text = .{ .color = words.ink(.quiet) } });
            if (o.clearable) if (hooks.clear) |f| {
                if (words.button(@src(), "Clear", .{}, .{ .gravity_y = 0.5, .font = words.font(.small), .padding = .{ .x = 4, .y = 1, .w = 4, .h = 1 } })) f(hooks.ctx, p);
            };
        }
    }
    return change;
}

/// Where a parameter's value comes from: "set here", "from column B" …;
/// `clearable` when it is set at the place shown and can be cleared.
pub const Origin = struct { text: []const u8, clearable: bool = false };

pub const Hooks = struct {
    /// Least width of the names' column.
    name_width: f32 = 120,
    ctx: *anyopaque = undefined,
    origin: ?*const fn (ctx: *anyopaque, p: *const Param) ?Origin = null,
    clear: ?*const fn (ctx: *anyopaque, p: *const Param) void = null,
    offer: ?*const fn (ctx: *anyopaque) void = null,
};

pub const Change = struct { index: usize, committed: bool };

/// One parameter's widgets; whether it changed (true: committed, false: a
/// slider dragging), null when it did not.
fn paramRow(p: *Param, name_width: f32, offer: *bool) ?bool {
    var vb: [64]u8 = undefined;
    const stepped = p.kind == .integer and p.max - p.min <= 24;
    const shown = switch (p.kind) {
        .integer => if (stepped) p.title else std.fmt.bufPrint(&vb, "{s}  {d}", .{ p.title, @as(i64, @intFromFloat(@round(p.value))) }) catch p.title,
        .number => std.fmt.bufPrint(&vb, "{s}  {d:.2}", .{ p.title, p.value }) catch p.title,
        else => p.title,
    };
    if (p.kind == .boolean) {
        var on = p.value != 0;
        _ = dvui.checkbox(@src(), &on, shown, .{ .gravity_y = 0.5 });
        const was = p.value != 0;
        p.value = @floatFromInt(@intFromBool(on));
        return if (was != on) true else null;
    }
    dvui.labelNoFmt(@src(), shown, .{}, .{ .gravity_y = 0.5, .min_size_content = .{ .w = name_width } });
    if (p.pick.len > 0) {
        // The host's list (a sheet's rows): a pull-down.
        refreshPick(p);
        var k: usize = @intFromFloat(p.value);
        if (p.choices.len > 0 and dvui.dropdown(@src(), p.choices, .{ .choice = &k }, .{}, .{ .expand = .horizontal, .gravity_y = 0.5 })) {
            p.value = @floatFromInt(k);
            p.setPicked(p.choices[k]);
            return true;
        }
        // None to pick: what a required extension can add.
        if (p.choices.len == 0) {
            words.text(@src(), "none in the document", .{}, .{ .gravity_y = 0.5, .color_text = .{ .color = words.ink(.quiet) } });
            offer.* = true;
        }
        return null;
    }
    switch (p.kind) {
        // More than a row of buttons holds: a pull-down.
        .choice => if (p.choices.len > 5) {
            var k: usize = @intFromFloat(p.value);
            if (!menus.dropdown(@src(), p.choices, &k, .{ .expand = .horizontal, .gravity_y = 0.5 })) return null;
            p.value = @floatFromInt(k);
            return true;
        } else {
            var got: ?bool = null;
            for (p.choices, 0..) |ch, k| {
                const on = @as(usize, @intFromFloat(p.value)) == k;
                if (dvui.button(@src(), ch, .{}, .{ .id_extra = k, .style = if (on) .highlight else .control })) {
                    p.value = @floatFromInt(k);
                    got = true;
                }
            }
            return got;
        },
        else => if (stepped) {
            // A short whole range: one step at a time, the value between.
            var got: ?bool = null;
            if (dvui.button(@src(), "\u{2212}", .{}, .{ .gravity_y = 0.5 }) and p.value > p.min) {
                p.value -= 1;
                got = true;
            }
            var nb: [24]u8 = undefined;
            dvui.labelNoFmt(@src(), std.fmt.bufPrint(&nb, "{d}", .{@as(i64, @intFromFloat(@round(p.value)))}) catch "?", .{}, .{ .gravity_y = 0.5, .min_size_content = .{ .w = 28 } });
            if (dvui.button(@src(), "+", .{}, .{ .gravity_y = 0.5 }) and p.value < p.max) {
                p.value += 1;
                got = true;
            }
            return got;
        } else {
            const span = p.max - p.min;
            var f: f32 = if (span > 0) @floatCast(std.math.clamp((p.value - p.min) / span, 0, 1)) else 0;
            if (dvui.slider(@src(), .{ .fraction = &f }, .{ .expand = .horizontal, .gravity_y = 0.5, .min_size_content = .{ .w = 160, .h = 18 } })) {
                p.value = p.min + f * span;
                if (p.kind == .integer) p.value = @round(p.value);
                return false;
            }
            return null;
        },
    }
}
