//! The project's spaces as one list of typed objects (Mnemopyx,
//! 2026-12-19: the first use of the Graven Object Model, gom4z). Space is
//! the base class; canvas (and its frames), sketch, sheet, flow and
//! manufacturing plan extend it. The list is in the project's order
//! (`Model.space_order`); the Browser lists it so, grouping by type only
//! when asked.
//!
//! The classes are a static type table (gom4z `Static`): their IDs are
//! fixed at compile time and one registry, shared by every document, holds
//! them. Stage 2 (19 Dec): a manufacturing plan's data lives in its
//! object's `ManufacturingPlan` part, and the list is saved through gom4z's
//! serialization (`File`: the objects as gom4z JSON, references by index).
//! Stage 3 (19 Dec): every kind's data lives in its object's part (canvas,
//! sketch, sheet, flow, plan); the model's lists point into them
//! (`Model.adopt`). A canvas, sketch, sheet or flow is still saved by the
//! native writer, one entry each (`.unsaved` here); spaces the Browser does
//! not list (own spaces, flows through tracks) have objects too.

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("graven_core");
const typed = @import("gom4z");
const manufacture = @import("manufacture.zig");
const model = @import("model.zig");
const sheet_model = @import("graven_sheet").model;
/// gom4z itself, for what reads the model through it (the inspector).
pub const gom = typed;
pub const Obj = typed.Obj;
pub const TypeId = typed.TypeId;
pub const ObjectId = core.ObjectId;
/// The classes extending Space, in the order the Browser groups them.
pub const Kind = enum { canvas, sketch, sheet, flow, plan };

/// The base class: what every space has (tagged: a class of the Graven
/// Object Model).
pub const Space = struct {
    pub const _class = .{};
    id: ObjectId = .none,
};

/// Each kind's own part: the kind's data (Mnemopyx, 2026-12-19: moved in
/// kind by kind; the model's lists point into these parts). Each space is
/// saved as its own archive entry, a gom4z binary tree (`writeObject`;
/// Mnemopyx, 2026-12-20: everything in the GOM tree serializable).
pub const Canvas = struct {
    pub const _class = .{ .extends = Space };
    space: model.Space = undefined,
};
pub const Sketch = struct {
    pub const _class = .{ .extends = Space };
    sketch: model.SketchItem = undefined,
};
/// A sheet: its data, and its place in the reactive model (Mnemopyx,
/// 2026-12-19: sheets on the reactive design; `sheet_react.zig`). `edits`
/// is `$state`: what the sheet's cells are, as the calc last took them
/// (`Calc.fingerprint`); the step `sheet.formulas` reads it and, through
/// `sources` (the sheets its formulas name), their `values`, and writes
/// `values`: bumped when any of its cells' text or value moved. Those
/// never saved: derived from the cells. The sheet's data (`sheet`) is
/// saved with the list, through gom4z serialization (19 Dec, Mnemopyx:
/// sheets' data structures in the GOM), no longer by the native writer.
pub const Sheet = struct {
    pub const _class = .{ .extends = Space };
    pub const _fields = .{ .edits = .unsaved, .values = .unsaved, .sources = .unsaved };
    pub const _react = .{ .state = .{ "edits", "values" } };
    sheet: model.LegendSheet = undefined,
    edits: u64 = 0,
    values: u64 = 0,
    sources: []typed.Ref(Sheet) = &.{},
};
pub const Flow = struct {
    pub const _class = .{ .extends = Space };
    flow: model.Flow = undefined,
};
/// A manufacturing plan: its data, saved with the list (gom4z JSON).
pub const Plan = struct {
    pub const _class = .{ .name = "ManufacturingPlan", .extends = Space };
    plan: manufacture.Plan = .{ .name = "" },
};

const kind_classes = .{ Canvas, Sketch, Sheet, Flow, Plan };

/// A model list's item as an object of the Graven Object Model
/// (Mnemopyx, 2026-12-20: "everything in the GOM tree ... legit
/// serializable GOM objects"): its class's one part holds the item's
/// value; the model's list points at it (`Model.adopt`), and each is
/// saved as an archive entry of its own (`writeObject`).
pub fn ItemClass(comptime T: type, comptime name: []const u8) type {
    return struct {
        pub const _class = .{ .name = name };
        data: T = undefined,
        pub const Data = T;
    };
}

/// The same, called `was` in older files.
fn ItemClassWas(comptime T: type, comptime name: []const u8, comptime was: []const u8) type {
    return struct {
        pub const _class = .{ .name = name, .was = was };
        data: T = undefined,
        pub const Data = T;
    };
}

/// The model's lists whose items are objects (beyond the spaces'), each
/// with its class.
pub const item_lists = .{
    .{ "generators", ItemClass(model.Generator, "TileSequenceBuilder") },
    .{ "panels", ItemClassWas(model.Face, "Face", "Panel") },
    .{ "tiles", ItemClass(model.Tile, "Tile") },
    .{ "styles", ItemClass(model.TextStyle, "TextStyle") },
    .{ "colours", ItemClass(model.DocColour, "Colour") },
    .{ "constraints", ItemClass(model.Constraint, "Constraint") },
    .{ "prototypes", ItemClass(model.TilePrototype, "TilePrototype") },
    .{ "figures", ItemClass(@import("figure.zig").Figure, "Figure") },
    .{ "image_files", ItemClass(model.ImageFile, "ImageFile") },
    .{ "references3d", ItemClass(model.Reference3d, "Reference3d") },
    .{ "machine_programs", ItemClass(model.MachineProgram, "MachineProgram") },
    .{ "cases", ItemClass(model.Case, "Case") },
    .{ "flow_placements", ItemClass(model.FlowPlacement, "FlowPlacement") },
    .{ "param_links", ItemClass(model.ParamLink, "ParamLink") },
    .{ "connector_styles", ItemClass(model.ConnectorStyle, "ConnectorStyle") },
    .{ "templates", ItemClass(model.StyleTemplate, "StyleTemplate") },
    .{ "articles", ItemClass(model.Article, "Article") },
    .{ "paragraph_styles", ItemClass(model.ParagraphStyle, "ParagraphStyle") },
    .{ "fill_styles", ItemClass(model.FillStyle, "FillStyle") },
    .{ "stroke_styles", ItemClass(model.StrokeStyle, "StrokeStyle") },
    .{ "processes", ItemClass(model.Process, "Process") },
    .{ "materials", ItemClass(manufacture.DocMaterial, "Material") },
    .{ "bindings", ItemClass(model.Binding, "Binding") },
};

const item_classes = blk: {
    var t: [item_lists.len]type = undefined;
    for (item_lists, 0..) |e, i| t[i] = e[1];
    break :blk t;
};

/// Whether model list `fname`'s items are item objects.
pub fn isItemList(comptime fname: []const u8) bool {
    inline for (item_lists) |e| if (comptime std.mem.eql(u8, e[0], fname)) return true;
    return false;
}

/// The class of list `fname`'s items.
pub fn ItemOf(comptime fname: []const u8) type {
    inline for (item_lists) |e| if (comptime std.mem.eql(u8, e[0], fname)) return e[1];
    @compileError(fname ++ " is not a list of item objects");
}

/// The item class whose data is `T`, if one's is.
pub fn ItemClassOf(comptime T: type) ?type {
    inline for (item_lists) |e| if (e[1].Data == T) return e[1];
    return null;
}

/// Elements nested in an object's data, each an object of its own (20 Dec,
/// Mnemopyx: everything in the GOM tree a GOM object): held in a
/// `Children(T)` list, saved in their owner's entry.
pub const child_classes = .{
    ItemClass(model.Stamp, "Stamp"),
    ItemClass(model.Grid, "Grid"),
    ItemClass(model.TileRegion, "Track"),
    ItemClass(model.CanvasTable, "Table"),
    ItemClass(model.GridInstance, "GridInstance"),
    ItemClass(model.Layer, "Layer"),
    ItemClass(model.SketchCaption, "Caption"),
    ItemClass(model.SketchDial, "Dial"),
    ItemClass(model.TileTrack, "PrototypeTrack"),
    ItemClass(model.RefPlane, "ReferencePlane"),
    ItemClass(model.PlacedModel, "PlacedModel"),
    ItemClass(model.Projection, "Projection"),
    ItemClass(model.FigurePlace, "FigurePlace"),
    ItemClass(model.SketchInset, "SketchInset"),
    ItemClass(model.Guide, "Guide"),
    ItemClass(model.Group, "Group"),
    ItemClass(model.Generated, "Generated"),
    ItemClass(model.Inset, "Inset"),
    ItemClass(model.Image, "Image"),
    ItemClass(model.PanelArt, "PanelArt"),
};

/// Classes older files hold that the model no longer keeps: read, then
/// dropped (`Model.adoptObject`). `MeasureUnit`: a measurement's display
/// unit by key, retired 20 Dec when measures came to carry their own unit.
pub const retired_classes = .{
    ItemClass(model.MeasureUnit, "MeasureUnit"),
};

/// Whether object `h` is of a retired class.
pub fn isRetired(h: Obj) bool {
    const r = registry();
    inline for (retired_classes) |C| if (r.isA(h.type, comptime S.id(C))) return true;
    return false;
}

/// The child class whose data is `T`, if one's is.
pub fn ChildClassOf(comptime T: type) ?type {
    inline for (child_classes) |C| if (C.Data == T) return C;
    return null;
}

/// The class (an item's or a child's) whose data is `T`.
fn ObjClassOf(comptime T: type) ?type {
    return ItemClassOf(T) orelse ChildClassOf(T);
}

/// A list of child objects of data `T` (`child_classes`), owned by the
/// object whose data holds it: what an `std.ArrayList(T)` of nested
/// elements was, each element now an object (its pointer stays put while
/// the list changes). Saved as references to them (`File`), written into
/// their owner's entry. `append`/`insert` make the objects (in the
/// document's arena, `al`); a removed one is left there.
pub fn Children(comptime T: type) type {
    return struct {
        const Self = @This();
        items: []*T = &.{},
        capacity: usize = 0,

        pub const empty: Self = .{};
        /// What it holds (marks a `Children` list).
        pub const Elem = T;
        pub const Slice = []*T;
        pub const File = []const RefOf(T);

        fn list(self: Self) std.ArrayList(*T) {
            var l: std.ArrayList(*T) = .empty;
            l.items = self.items;
            l.capacity = self.capacity;
            return l;
        }
        fn set(self: *Self, l: std.ArrayList(*T)) void {
            self.items = l.items;
            self.capacity = l.capacity;
        }

        /// A new object holding `v`, at the end.
        pub fn append(self: *Self, al: Allocator, v: T) Allocator.Error!void {
            _ = try self.add(al, v);
        }
        /// The same, giving the new object's data.
        pub fn add(self: *Self, al: Allocator, v: T) Allocator.Error!*T {
            const p = try newObjectData(T, al, v);
            try self.appendObject(al, p);
            return p;
        }
        /// Object data `p` (made by `newObjectData`) at the end.
        pub fn appendObject(self: *Self, al: Allocator, p: *T) Allocator.Error!void {
            var l = self.list();
            try l.append(al, p);
            self.set(l);
        }
        pub fn appendSlice(self: *Self, al: Allocator, vs: []const T) Allocator.Error!void {
            for (vs) |v| try self.append(al, v);
        }
        /// A new object holding `v`, at `i`.
        pub fn insert(self: *Self, al: Allocator, i: usize, v: T) Allocator.Error!void {
            const p = try newObjectData(T, al, v);
            var l = self.list();
            try l.insert(al, i, p);
            self.set(l);
        }
        /// Object data `p` (one made, or taken out of another list by
        /// `takeObject`) at `i`.
        pub fn insertObject(self: *Self, al: Allocator, i: usize, p: *T) Allocator.Error!void {
            var l = self.list();
            try l.insert(al, i, p);
            self.set(l);
        }
        /// New objects holding `vs`, in order, from `i` on.
        pub fn insertSlice(self: *Self, al: Allocator, i: usize, vs: []const T) Allocator.Error!void {
            for (vs, 0..) |v, k| try self.insert(al, i + k, v);
        }
        /// Takes item `i` out as it is, to go into another list: the same
        /// object, so references to it hold.
        pub fn takeObject(self: *Self, i: usize) *T {
            var l = self.list();
            const p = l.orderedRemove(i);
            self.set(l);
            return p;
        }
        /// Takes item `i` out, giving its value (its object stays in the
        /// arena: references to it still read it).
        pub fn orderedRemove(self: *Self, i: usize) T {
            var l = self.list();
            const p = l.orderedRemove(i);
            self.set(l);
            return p.*;
        }
        pub fn swapRemove(self: *Self, i: usize) T {
            var l = self.list();
            const p = l.swapRemove(i);
            self.set(l);
            return p.*;
        }
        pub fn pop(self: *Self) ?T {
            var l = self.list();
            const p = l.pop() orelse return null;
            self.set(l);
            return p.*;
        }
        pub fn clearRetainingCapacity(self: *Self) void {
            self.items.len = 0;
        }
        pub fn shrinkRetainingCapacity(self: *Self, n: usize) void {
            self.items.len = n;
        }
        pub fn deinit(self: *Self, al: Allocator) void {
            var l = self.list();
            l.deinit(al);
            self.* = .{};
        }
        /// Its items' values, copied into a slice from `al`.
        pub fn values(self: Self, al: Allocator) Allocator.Error![]T {
            const out = try al.alloc(T, self.items.len);
            for (self.items, out) |p, *v| v.* = p.*;
            return out;
        }
        /// New objects holding `vs`, in order.
        pub fn from(al: Allocator, vs: []const T) Allocator.Error!Self {
            var out: Self = .{};
            for (vs) |v| try out.append(al, v);
            return out;
        }
        /// Its items become `vs`, in order: an object whose ID one of `vs`
        /// has (a `T` with an `id`) is kept and given that value, so
        /// references to it hold; the rest are new objects.
        pub fn setValues(self: *Self, al: Allocator, vs: []const T) Allocator.Error!void {
            var l: std.ArrayList(*T) = try .initCapacity(al, vs.len);
            for (vs) |v| {
                const kept: ?*T = if (comptime @hasField(T, "id")) for (self.items) |p| {
                    if (@intFromEnum(p.id) != 0 and p.id == v.id) break p;
                } else null else null;
                if (kept) |p| {
                    p.* = v;
                    l.appendAssumeCapacity(p);
                } else l.appendAssumeCapacity(try newObjectData(T, al, v));
            }
            self.set(l);
        }
        /// A copy: new objects holding the same values.
        pub fn clone(self: Self, al: Allocator) Allocator.Error!Self {
            var out: Self = .{};
            for (self.items) |p| try out.append(al, p.*);
            return out;
        }

        /// In JSON (an extension's arguments and results): its items'
        /// values, in order.
        pub fn jsonStringify(v: Self, w: anytype) !void {
            try w.beginArray();
            for (v.items) |p| try w.write(p.*);
            try w.endArray();
        }
        pub fn jsonParse(a: Allocator, source: anytype, options: std.json.ParseOptions) !Self {
            const vs = try std.json.innerParse([]const T, a, source, options);
            var out: Self = .{};
            for (vs) |x| try out.append(a, x);
            return out;
        }
        pub fn jsonParseFromValue(a: Allocator, source: std.json.Value, options: std.json.ParseOptions) !Self {
            const vs = try std.json.innerParseFromValue([]const T, a, source, options);
            var out: Self = .{};
            for (vs) |x| try out.append(a, x);
            return out;
        }

        pub fn toFile(v: Self, a: Allocator) Allocator.Error!File {
            const out = try a.alloc(RefOf(T), v.items.len);
            for (v.items, out) |p, *r| r.* = refTo(T, p);
            return out;
        }
        pub fn fromFile(f: File, a: Allocator) !Self {
            var l: std.ArrayList(*T) = try .initCapacity(a, f.len);
            for (f) |r| l.appendAssumeCapacity(deref(T, r) orelse return error.BadFile);
            return .{ .items = l.items, .capacity = l.capacity };
        }
    };
}

/// A `Children` list met by its type at run time: its objects.
pub const ChildList = struct {
    data_at: usize,
    class: TypeId,

    pub fn count(_: ChildList, list: *const anyopaque) usize {
        return @as(*const []*anyopaque, @ptrCast(@alignCast(list))).len;
    }
    pub fn at(l: ChildList, list: *const anyopaque, i: usize) Obj {
        const p: [*]u8 = @ptrCast(@as(*const []*anyopaque, @ptrCast(@alignCast(list))).*[i]);
        return .{ .ptr = @ptrCast(p - l.data_at), .type = l.class };
    }
};

/// The `Children` list values of type `t` are, if they are one.
pub fn childrenOf(r: *const typed.Registry, t: TypeId) ?ChildList {
    inline for (child_classes) |C| {
        comptime std.debug.assert(@offsetOf(Children(C.Data), "items") == 0);
        if (r.idOf(Children(C.Data)) == t) {
            const L = comptime typed.layoutOf(C);
            return .{ .data_at = comptime L.offsets[L.offsets.len - 1] + @offsetOf(C, "data"), .class = comptime S.id(C) };
        }
    }
    return null;
}

/// The field of its object's part data `T` (a space's or an item's) is in.
pub fn dataFieldOf(comptime T: type) []const u8 {
    return if (kindOfData(T)) |k| dataField(k) else "data";
}

/// A reference to a list item of type `T` (its object, `ItemClass`):
/// what a model field naming another item holds, in place of its ID
/// (20 Dec, step 3: saved as a GOM reference, by number between entries).
/// A space's data too (a sheet, a flow …: its kind's class).
pub fn RefOf(comptime T: type) type {
    // Items first: a space's data may hold references to items, and
    // looking among the kinds would need its own layout.
    if (comptime ObjClassOf(T)) |C| return typed.Ref(C);
    // A space's data named directly (a space's own data may refer to
    // another space: asking each kind's layout would need its own).
    if (comptime kindNamed(T)) |k| return typed.Ref(PartOf(k));
    return typed.Ref(PartOf(kindOfData(T) orelse @compileError(@typeName(T) ++ " is not a list's item or a space's data")));
}

/// Item or space data `T` of object `h`, if `h` is one of its class.
pub fn dataIfOf(comptime T: type, h: Obj) ?*T {
    if (comptime kindOfData(T)) |k| {
        const part = S.partAs(registry(), PartOf(k), h) orelse return null;
        return &@field(part, dataField(k));
    }
    const part = RefOf(T).of(h).get(registry()) orelse return null;
    return &part.data;
}

/// A reference to item or space data `p` (null: none).
pub fn refTo(comptime T: type, p: ?*T) RefOf(T) {
    return .of(if (p) |x| objectOfData(T, x) else null);
}

/// The item or space data `r` refers to (null for none).
pub fn deref(comptime T: type, r: RefOf(T)) ?*T {
    const h = r.obj() orelse return null;
    if (comptime kindOfData(T)) |k| return dataOf(k, h);
    const part = r.get(registry()) orelse return null;
    return &part.data;
}

/// Whether `C` is a space kind's class (Canvas, Sketch …).
pub fn isKindClass(comptime C: type) bool {
    inline for (kind_classes) |k| if (k == C) return true;
    return false;
}

/// What a reference `RefOf(T)` refers to: `T`.
pub fn DataOfRef(comptime R: type) type {
    if (ItemOfRef(R)) |T| return T;
    @compileError("not a reference to an item or a space: " ++ @typeName(R));
}

/// The same; null for a reference to something inside an item (a
/// formula, a sketch's parts).
pub fn ItemOfRef(comptime R: type) ?type {
    const C = R.Target;
    if (@hasDecl(C, "Data")) return C.Data;
    inline for (comptime std.enums.values(Kind)) |k| if (PartOf(k) == C) return Data(k);
    return null;
}

/// Whether values of `T` live in objects (a space's or an item's data).
pub fn isObjectData(comptime T: type) bool {
    return kindOfData(T) != null or ItemClassOf(T) != null;
}

/// A new object holding `v` (a space's or an item's data), by `al` (a
/// document's arena): its data.
pub fn newObjectData(comptime T: type, al: Allocator, v: T) Allocator.Error!*T {
    if (comptime kindOfData(T)) |k| return dataOf(k, try makeWith(k, al, v));
    const C = comptime ObjClassOf(T).?;
    const h = registry().create(al, comptime S.id(C)) catch |e| return switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        else => unreachable,
    };
    const p = &S.partAs(registry(), C, h).?.data;
    p.* = v;
    return p;
}

/// The object holding data `p` (a space's or an item's).
pub fn objectOfData(comptime T: type, p: *T) Obj {
    if (comptime kindOfData(T)) |k| return objectOf(k, p);
    const C = comptime ObjClassOf(T).?;
    const L = comptime typed.layoutOf(C);
    const part: *C = @fieldParentPtr("data", p);
    const bytes: [*]u8 = @ptrCast(part);
    // Graven's classes are leaves: data of `C` is in an object of class
    // `C` exactly (objects carry no type; this knows it).
    return .{ .ptr = @ptrCast(bytes - L.offsets[L.offsets.len - 1]), .type = comptime S.id(C) };
}
const kind_names = @typeInfo(Kind).@"enum".field_names;

/// The space classes' static type table: IDs fixed at compile time.
/// The sheet model's classes (formulas) come first, as in the sheet
/// model's own registry, so a formula's type is the same in both.
/// The document's own saved fields, as an object: its archive's
/// document entry (20 Dec).
pub const Document = ItemClass(model.DocumentRoot, "Document");

///
/// After them, at compile time too, every other type read by its
/// description: sketches' composites, the whole model (inspection, copies),
/// and what is saved as a value (history's arguments, the recovery log's
/// segments). The program holds the table, not what makes it.
pub const S = typed.StaticWith(sheet_types ++ kind_classes ++ .{@import("sheet_react.zig").SlotLink} ++ item_classes ++ .{Document} ++ child_classes ++ retired_classes ++ .{@import("reactive.zig").Part}, described);
const sheet_types = .{sheet_model.Formula};
const composite_objects = @import("zparades_sketch").group.objects;
const described = blk: {
    const history = @import("history.zig");
    var out: []const type = &.{};
    for (composite_objects.classes) |C| out = out ++ &[_]type{C};
    out = out ++ &[_]type{model.Model};
    for (@typeInfo(history.Op).@"union".field_types) |A| out = out ++ &[_]type{A};
    break :blk out ++ &[_]type{ history.Segment, history.Meta, []const model.sheet_block_.Edit };
};

/// Objects live in the model's arena, freed whole, so not tracked for
/// escapes (they would outlast it in `live`).
var registry_: typed.Registry = .{ .base = &S.table, .track = false };
var registry_ready: bool = false;

/// The model's type in the registry (`registry()`): every type in it, so
/// the model is read at run time by its type table.
pub fn modelType() TypeId {
    return comptime S.find(model.Model).?;
}
var registry_lock: std.Io.Mutex = .init;

/// The one registry every document's spaces are made in (its types only:
/// the objects are each document's).
pub fn registry() *typed.Registry {
    if (@atomicLoad(bool, &registry_ready, .acquire)) return &registry_;
    const io = std.Io.Threaded.global_single_threaded.io();
    registry_lock.lockUncancelable(io);
    defer registry_lock.unlock(io);
    if (!registry_ready) {
        // Formulas and sketches' composite objects are made in it.
        sheet_model.gom_registry = &registry_;
        composite_objects.registry = &registry_;
        // Room for the classes only files have (`readObject`): added while
        // other threads read the table, which so stays where it is.
        registry_.added.ensureUnusedCapacity(std.heap.page_allocator, 8192) catch @panic("out of memory making the space types");
        @atomicStore(bool, &registry_ready, true, .release);
    }
    return &registry_;
}

pub fn typeOf(k: Kind) TypeId {
    return switch (k) {
        inline else => |x| comptime S.id(kind_classes[@intFromEnum(x)]),
    };
}

/// What class a space is.
pub fn kindOf(h: Obj) Kind {
    return kindIf(h).?;
}

/// The kind of space `h` is, if it is one this Graven has.
pub fn kindIf(h: Obj) ?Kind {
    const r = registry();
    inline for (kind_names, 0..) |name, i| {
        if (r.isA(h.type, comptime S.id(kind_classes[i]))) return @field(Kind, name);
    }
    return null;
}

pub fn idOf(h: Obj) ObjectId {
    return S.partAs(registry(), Space, h).?.id;
}

/// A new space of class `k` (by `al`: a document's arena; never freed on
/// its own).
pub fn make(al: Allocator, k: Kind, id: ObjectId) Allocator.Error!Obj {
    const h = registry().create(al, typeOf(k)) catch |e| return switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        else => unreachable,
    };
    S.partAs(registry(), Space, h).?.id = id;
    return h;
}

/// The part class of kind `k`, and the name of its data field (a kind
/// whose data has moved in).
fn PartOf(comptime k: Kind) type {
    return kind_classes[@intFromEnum(k)];
}
fn dataField(comptime k: Kind) []const u8 {
    return switch (k) {
        .canvas => "space",
        .sketch => "sketch",
        .sheet => "sheet",
        .flow => "flow",
        .plan => "plan",
    };
}
/// The type of kind `k`'s data.
pub fn Data(comptime k: Kind) type {
    if (!@hasField(PartOf(k), dataField(k))) return void;
    return @FieldType(PartOf(k), dataField(k));
}

/// The data space `h` (of kind `k`) holds: its part's.
pub fn dataOf(comptime k: Kind, h: Obj) *Data(k) {
    return &@field(S.partAs(registry(), PartOf(k), h).?, dataField(k));
}

/// The object holding data `p` (`dataOf` back).
pub fn objectOf(comptime k: Kind, p: *Data(k)) Obj {
    const L = comptime typed.layoutOf(PartOf(k));
    const part: *PartOf(k) = @fieldParentPtr(dataField(k), p);
    const bytes: [*]u8 = @ptrCast(part);
    return .{ .ptr = @ptrCast(bytes - L.offsets[L.offsets.len - 1]), .type = typeOf(k) };
}

/// A new object of kind `k` holding `v` (by `al`, a document's arena).
pub fn makeWith(comptime k: Kind, al: Allocator, v: Data(k)) Allocator.Error!Obj {
    const h = try make(al, k, v.id);
    dataOf(k, h).* = v;
    return h;
}

/// The kind whose data is of type `T`, if one's is.
/// The kind whose data is `T`, by name, without looking at any kind's
/// layout (the types in the kinds' parts).
fn kindNamed(comptime T: type) ?Kind {
    if (T == model.Space) return .canvas;
    if (T == model.SketchItem) return .sketch;
    if (T == model.LegendSheet) return .sheet;
    if (T == model.Flow) return .flow;
    if (T == model.manufacture.Plan) return .plan;
    return null;
}

pub fn kindOfData(comptime T: type) ?Kind {
    if (comptime kindNamed(T)) |k| return k;
    inline for (comptime std.enums.values(Kind)) |k| {
        if (@hasField(PartOf(k), dataField(k)) and Data(k) == T) return k;
    }
    return null;
}

/// Object `h` (a space or a list's item) as a gom4z binary tree (it and the objects it refers to:
/// a sheet's formulas), for its archive entry; its types' descriptors go
/// into `types`, the archive's one table (`writeTypes`).
/// Objects saved in other entries (`outside`, each by its number among
/// the archive's objects) are referred to by number, never written in.
/// What a newer Graven wrote of them (`kept`) goes in as it was.
pub fn writeObject(a: Allocator, h: Obj, types: *typed.serial.binary.TypeTable, outside: ?*const Outside, kept: ?*const Kept) Allocator.Error![]u8 {
    var w: std.Io.Writer.Allocating = .init(a);
    typed.serial.writeWith(registry(), a, &.{h}, &w.writer, .{ .types = types, .outside = outside, .kept = kept }) catch return error.OutOfMemory;
    return w.written();
}

pub const Outside = typed.serial.Outside;
pub const Later = typed.serial.Later;
pub const Kept = typed.serial.Kept;

/// The archive's type table, after its spaces are written.
pub fn writeTypes(a: Allocator, types: *const typed.serial.binary.TypeTable) Allocator.Error![]u8 {
    var w: std.Io.Writer.Allocating = .init(a);
    types.write(registry(), a, &w.writer) catch return error.OutOfMemory;
    return w.written();
}

pub const Types = typed.serial.binary.Types;

/// An archive's type table read (`writeTypes` back); its strings in
/// `bytes`.
pub fn readTypes(al: Allocator, bytes: []const u8) !Types {
    return typed.serial.binary.readTypes(al, bytes);
}

/// Whether an entry's bytes are a gom4z tree (`writeObject`'s).
pub fn isObject(bytes: []const u8) bool {
    return typed.serial.binary.isBinary(bytes);
}

/// The document's object for `root`, to be written (`writeObject`).
pub fn documentObject(a: Allocator, root: model.DocumentRoot) Allocator.Error!Obj {
    const h = registry().create(a, comptime S.id(Document)) catch |e| return switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        else => unreachable,
    };
    registry().partAs(Document, h).?.data = root;
    return h;
}

/// The document's own fields in object `h`, if it is the document's.
pub fn documentOf(h: Obj) ?*model.DocumentRoot {
    const p = registry().partAs(Document, h) orelse return null;
    return &p.data;
}

/// Held while entries written with `types` are read, if they name classes
/// the registry lacks: it is added to then (null: nothing to hold).
pub fn holdForNew(types: *const Types) ?*std.Io.Mutex {
    if (!typed.serial.binary.hasNewClass(registry(), types)) return null;
    registry_lock.lockUncancelable(std.Io.Threaded.global_single_threaded.io());
    return &registry_lock;
}

pub fn letGo(held: ?*std.Io.Mutex) void {
    if (held) |l| l.unlock(std.Io.Threaded.global_single_threaded.io());
}

/// The object an entry holds, a space or an item (`writeObject` back),
/// made by `a` (the document's arena). References to objects in other
/// entries go into `later`, set once every entry is read
/// (`Later.resolve`); what this Graven does not know, into `kept`.
pub fn readObject(a: Allocator, bytes: []const u8, types: ?*const Types, later: ?*Later, kept: ?*Kept) !typed.serial.Tree {
    // (Classes only the file has are the registry's, not the document's.)
    const tree = try typed.serial.readWith(registry(), a, a, bytes, .{ .types = types, .types_al = std.heap.page_allocator, .later = later, .later_al = a, .kept = kept });
    if (tree.roots.len != 1) return error.BadFile;
    return tree;
}

pub fn planOf(h: Obj) *manufacture.Plan {
    return dataOf(.plan, h);
}
pub fn planObject(p: *manufacture.Plan) Obj {
    return objectOf(.plan, p);
}
pub fn makePlan(al: Allocator, p: manufacture.Plan) Allocator.Error!Obj {
    return makeWith(.plan, al, p);
}

pub const SpaceList = struct {
    /// In the project's order.
    items: std.ArrayList(Obj) = .empty,

    /// Saved as gom4z serialization: every space object in order (the
    /// roots), each part's fields by name.
    pub const File = []const u8;

    pub fn toFile(l: SpaceList, a: Allocator) Allocator.Error!File {
        var w: std.Io.Writer.Allocating = .init(a);
        typed.serial.write(registry(), a, l.items.items, &w.writer) catch return error.OutOfMemory;
        return w.written();
    }

    pub fn fromFile(f: File, a: Allocator) !SpaceList {
        if (f.len == 0) return .{};
        const tree = try typed.serial.read(registry(), a, a, f);
        var l: SpaceList = .{};
        try l.items.appendSlice(a, tree.roots);
        return l;
    }

    /// What class a space is.
    pub fn kindOf(l: *const SpaceList, h: Obj) Kind {
        _ = l;
        return kindOf_(h);
    }

    pub fn idOf(l: *const SpaceList, h: Obj) ObjectId {
        _ = l;
        return idOf_(h);
    }

    /// Makes the list hold exactly `present` (each space's ID and class,
    /// grouped by class; a plan's own object), in `order` first, the rest
    /// after in the order given; then `order` is the list's. Spaces kept
    /// are the same objects.
    pub fn sync(l: *SpaceList, al: Allocator, present: []const Entry, order: *core.Sequence(void)) !void {
        var by_id: std.AutoHashMapUnmanaged(ObjectId, Entry) = .empty;
        defer by_id.deinit(al);
        for (present) |e| try by_id.put(al, e.id, e);
        var old: std.AutoHashMapUnmanaged(ObjectId, Obj) = .empty;
        defer old.deinit(al);
        for (l.items.items) |h| try old.put(al, idOf_(h), h);
        var next: std.ArrayList(Obj) = .empty;
        var placed: std.AutoHashMapUnmanaged(ObjectId, void) = .empty;
        defer placed.deinit(al);
        var it = order.iterator();
        while (it.next()) |id| {
            const e = by_id.get(id) orelse continue;
            if ((try placed.getOrPut(al, id)).found_existing) continue;
            try next.append(al, try keepOrMake(al, &old, e));
        }
        for (present) |e| {
            if ((try placed.getOrPut(al, e.id)).found_existing) continue;
            try next.append(al, try keepOrMake(al, &old, e));
        }
        l.items = next;
        // The order is the list's: what has gone dropped, what is new added.
        var same = order.len() == next.items.len;
        if (same) for (next.items, 0..) |h, i| {
            if (order.at(@intCast(i)) != idOf_(h)) {
                same = false;
                break;
            }
        };
        if (!same) {
            order.deinit(al);
            order.* = .empty;
            for (next.items) |h| try order.insert(al, order.len(), &.{idOf_(h)});
        }
    }

    fn keepOrMake(al: Allocator, old: *std.AutoHashMapUnmanaged(ObjectId, Obj), e: Entry) Allocator.Error!Obj {
        if (e.obj) |h| return h;
        if (old.get(e.id)) |h| if (registry().isA(h.type, typeOf(e.kind))) return h;
        return make(al, e.kind, e.id);
    }

    /// Moves the space at `from` to `to` (both list places).
    pub fn move(l: *SpaceList, al: Allocator, from: usize, to: usize, order: *core.Sequence(void)) !void {
        const h = l.items.orderedRemove(from);
        try l.items.insert(al, to, h);
        order.deinit(al);
        order.* = .empty;
        for (l.items.items) |x| try order.insert(al, order.len(), &.{idOf_(x)});
    }
};

const kindOf_ = kindOf;
const idOf_ = idOf;

/// A space present in the model: its ID and class, and, for one whose
/// data lives in its object (a plan), that object.
pub const Entry = struct { id: ObjectId, kind: Kind, obj: ?Obj = null };

test "kept in order, new ones after, each its class" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const al = arena.allocator();
    var l: SpaceList = .{};
    var order: core.Sequence(void) = .empty;
    const a: ObjectId = @enumFromInt(1);
    const b: ObjectId = @enumFromInt(2);
    const c: ObjectId = @enumFromInt(3);
    try l.sync(al, &.{ .{ .id = a, .kind = .canvas }, .{ .id = b, .kind = .sketch } }, &order);
    try std.testing.expectEqual(@as(usize, 2), order.len());
    const kept = l.items.items[1];
    try l.move(al, 1, 0, &order);
    try l.sync(al, &.{ .{ .id = a, .kind = .canvas }, .{ .id = b, .kind = .sketch }, .{ .id = c, .kind = .plan } }, &order);
    try std.testing.expectEqual(kept, l.items.items[0]);
    try std.testing.expectEqual(b, order.at(0));
    try std.testing.expectEqual(a, order.at(1));
    try std.testing.expectEqual(c, order.at(2));
    try std.testing.expectEqual(Kind.plan, l.kindOf(l.items.items[2]));
    try std.testing.expectEqual(Kind.sketch, l.kindOf(l.items.items[0]));
}
