//! Undo, redo and the op log.
//!
//! Every change to a model goes through an action: a `Model` function,
//! named in `actions`, called with its arguments. `History.do` calls it and
//! logs it as an `Op` (the action's name and a copy of its arguments). The
//! log runs from a checkpoint, the model as it was at some point, kept as
//! native-format bytes.
//!
//! Undo restores the checkpoint and replays every logged step after it but
//! the last (a sheet's edits are undone by their opposites instead); no
//! copy of the document is kept to make it shorter (Mnemopyx, 2026-12-26); redo applies undone steps again; a new step after an undo drops
//! what could have been redone. Replay is exact because actions are pure:
//! the same model and arguments give the same result, IDs included.
//!
//! A step is one or more ops undone together. Ops given the same merge key
//! one after another join one step (a run of arrow-key nudges, typing into
//! one label); `join` adds an op to the step before it (a clean-up the app
//! makes after an edit). What no single action expresses (loading a
//! sample) is logged as a snapshot of the model after it.
//!
//! The history is bounded: past a number of steps or a memory budget, the
//! oldest steps are folded into the checkpoint (`Limits`) and can no
//! longer be undone.

const std = @import("std");
const measure = @import("measure.zig");
const model = @import("model.zig");
const space_list = @import("space_list.zig");
const native = @import("graven_format_native");
const constrain = @import("constrain.zig");
const core_id = @import("graven_core").id;
const sheet_edit = @import("graven_sheet").edit;
const SheetEdit = model.sheet_block_.Edit;
const Model = model.Model;
const Allocator = std.mem.Allocator;

/// The `Model` functions that change a model, which the op log records.
pub const actions = [_][:0]const u8{
    "startCanvas",               "setCanvasUnits",        "setSpaceUnits",        "addFrame",              "setFrameBound",          "markFrameNameDefault",
    "setSheet",                  "setMargins",            "setRulerOrigin",       "setUnits",              "nameWorksheet",          "placePanel",
    "movePanel",                 "removePanel",           "setPanelMargins",      "setPanelFolds",         "setPanelLayer",          "setPlacedModelLayer",
    "moveUnhandled",             "setUnhandledLayer",     "releasePanel",         "addArt",                "moveArt",                "removeArt",
    "setArtWrap",                "setTransform",       "setPivot",          "addClosedTrack",
    "setRing",                   "setArtWrapsTracks",     "setArtCutout",         "setArtCorner",          "addTracks",              "insertTile",
    "insertBlank",               "insertRun",             "insertBreak",          "removeAt",              "removeTile",             "setTileSize",
    "setTilePrototype",          "setRunContent",         "setBind",              "setTrackFlow",          "setSegmentLength",       "moveSegment",
    "trimSegments",              "addStyle",              "setCapHeight",         "addPrototype",          "duplicatePrototype",     "removePrototype",
    "setPrototype",              "setPrototypeArt",       "setLayerPaint",        "makeGroup",             "ungroup",                "moveGroup",
    "moveToSpace",               "copyToSpace",           "pasteObjects", "addView",              "moveView",              "setViewScale",           "removeView",
    "addLayer",                  "setLayer",              "moveLayer",            "removeLayer",           "addImage",               "setImage",
    "removeImage",               "renameStyle",           "setStyleBase",         "setStyleFace",          "setStyleRule",           "addParagraphStyle",
    "setParagraphStyle",         "removeStyle",           "insertParagraph",      "setParagraphAt",        "setParaKindAt",          "setHeadingStyle",
    "addHeadingStyles",          "setFlowTemplate",       "setEmSize",            "addConstraint",         "setConstraintValue",     "setConstraintPlace",
    "setConstraintDriving",      "removeConstraint",      "setObjectOrigin",      "addEqualSet",           "removeConstraintMember", "addControlPoint",
    "bendPath",                  "moveControlPoint",      "removeControlPoint",   "joinTracks",            "unjoinTrack",            "threadTracks",
    "placeObjects",              "insertText",            "insertMarkup",         "deleteRange",           "setEmphasis",            "changeCase",
    "breakAt",                   "insertEquation",        "insertTable",          "setTableCell",          "setTable",               "addSketch",
    "addSketchSpace",            "homeSpace",             "removeSketch",         "removeSpace",           "addSketchView",          "moveSketchView",
    "removeSketchView",          "renameSketch",          "editSketch",           "editSketchDraft",       "editSketchRun",          "acceptSketch",
    "discardSketchDraft",        "setInkDraft",           "setFillDraft",         "inkPiecesDraft",        "fillPiecesDraft",        "fillXorDraft",
    "setCellFill",               "addDrawing",            "setSketchDrawing",     "setPanelDrawing",       "makeSketchPanel",        "insertSketchPanel",
    "makePanelTile",             "placePanelTile",        "movePanelTile",        "makeTileFromGroup",     "explodePanelTile",       "setPanelIslands",       "reattachPanel",         "setFaceFill", "setFaceHolds", "drawOutline", "remakeOutline",
    "applySketch",               "addPictureSlot",        "setPrototypeColours",  "addColourArea",         "addPrototypeTable",      "setPrototypeTable",
    "addBackFace",               "removePrototypeTable",  "addCanvasTable",       "setCanvasTable",        "removeCanvasTable",      "setPrototypeSketchOffset",
    "setPrototypeSketchCentred", "removePrototypeSketch", "setTileParam",         "addGrid",               "addArray",               "addShape",
    "setShapeParam",             "setPanelPromoted",      "setPanelWrap",         "addCaption",            "addSketchText",          "setTextInk",
    "clearTextPen",              "setDialLabels",         "setDialOrientation",   "addStrokeStyle",        "copyStrokeStyle",       "setStrokeStyle",         "setConnectorStyle",
    "setConnectorKind",          "setConnectorLevel",     "addConnection",        "setConnectorShape",     "setCurrentStroke",       "setInk",
    "addFillStyle",              "setFillStyle",          "setCurrentFill",       "setFill",               "addLinkedGrid",          "setGridShape",
    "moveGrid",                  "removeGrid",            "addStamp",             "setStamp",              "removeStamp",            "addInstance",
    "fillGrid",                  "placeInstance",         "setInstanceSpan",      "bindInstance",          "unbindInstance",         "removeInstance",
    "addPrototypeTrack",         "setPrototypeTrack",     "removePrototypeTrack", "setTileTrackText",      "setTrackText",           "addShapeSketch",
    "setPanelFab",               "addFabLayer",           "setSketchSupport",      "drawSupport",      "typeHoleSize",          "addFlow",              "addPageLayout",         "setRegionBody",          "addArticle",
    "setArticle",                "setArticlePages",       "renameFlow",           "assignTrack",           "detachTrack",            "placeFlowRange",
    "removeFlowPlacement",       "removeFlow",            "addFlowSource",        "placeInFlow",           "insertBreakIn",          "setParagraphAtIn",
    "setParaKindAtIn",           "addSheet",              "makeSheet",            "bindSheetRows",         "addBuildSheet",          "setSheetBuild",
    "setSheetQuantity",          "stopBuildSheet",        "makeTextSheet",        "setSheetShown",         "setSheetCell",           "addSheetRow",
    "removeSheetRow",            "addSheetColumn",        "removeSheetColumn",    "renameSheet",           "removeSheet",            "renameTile",
    "addSheetSource",            "addBuiltinSheet",       "copySheet",            "setSheetColumnMeasure", "linkParam",              "unlinkParam",
    "bindParam",                 "unbindParam",           "bindSlot",             "unbindSlot",            "bindDial",               "bindTrack",
    "bindTileSlot",              "unbind",                "setPanelSize",         "moveRegion",            "setRegionSize",          "setTrackSize",
    "setLeading",                "copyStyle",             "copyParagraphStyle",   "addStyleTemplate",      "renameStyleTemplate",    "deriveStyle",
    "setTemplateLeading",        "addCase",               "setCaseKey",           "splitAt",               "setFlowStyle",           "setLinePitch",
    "setItemGap",                "renameRegion",          "nameKeysInOrder",      "renamePanel",           "addProcess",             "setProcess",
    "removeProcess",             "setPanelProcess",       "addMaterial",          "setMaterial",           "removeMaterial",         "addPlan",
    "setPlan",                   "removePlan",            "setActivePlan",        "setMetadata",           "removeRegion",           "setOrientation",
    "splitIntoTracks",           "addGuide",              "setGuide",             "removeGuide",           "nameKeysInPanel",        "setOverlay",
    "setGridSpacing",            "addFigure",             "addImageFile",         "addLinkedImageFile",    "linkImageFile",          "addLinkedImage",
    "linkImage",                 "placeFigure",           "placeFigureOnPanel",   "setFigureArtWidth",     "replaceFigure",          "setPlaceBorder",
    "setArtBorder",              "setFigurePlace",        "removeFigurePlace",    "renameFigure",          "removeFigure",           "addReference3d",
    "setReference3d",            "removeReference3d",     "addMachineProgram",    "setMachineProgram",     "removeMachineProgram",   "addPlacedModel",
    "setPlacedModel",            "removePlacedModel",     "addColour",            "addColourSheet",        "colourByName",           "setColourValue",
    "detachColour",              "setStrokeColour",       "setFillColour",        "setStrokeColourByName", "setFillColourByName",    "makeRowsSheet",
    "setFlowFirstOrder",         "galleySpace",           "setFlowMarkup",        "addGenerated",          "setGeneratedArgs",       "moveGenerated",
    "removeGenerated",           "addProjection",         "setProjection",        "removeProjection",      "addRefPlane",            "setRefPlane",
    "removeRefPlane",            "addReferencePlane",     "mergeSheetCells",      "unmergeSheetCells",     "addWorksheet",           "renameSheetColumn",
    "addSheetCsv",           "reloadSheetCsv",       "applySheetBlock",       "moveSheetCells",         "addWorksheetGrid",
    "setWorkbookStyle",          "setMark",               "renameObject",          "newFrame",              "newSketch",             "addSketchFrom",
};

fn Fn(comptime name: []const u8) type {
    return @TypeOf(@field(Model, name));
}

/// An action's arguments after the model, as a tuple.
pub fn Args(comptime name: []const u8) type {
    const params = @typeInfo(Fn(name)).@"fn".param_types;
    var types: [params.len - 1]type = undefined;
    for (params[1..], &types) |p, *t| t.* = p.?;
    return @Tuple(&types);
}

/// What an action returns, its error set aside.
pub fn Result(comptime name: []const u8) type {
    const R = @typeInfo(Fn(name)).@"fn".return_type.?;
    return switch (@typeInfo(R)) {
        .error_union => |e| e.payload,
        else => R,
    };
}

/// Which action an op is, or a snapshot.
pub const Tag = blk: {
    var names: [actions.len + 1][]const u8 = undefined;
    for (actions, 0..) |a, i| names[i] = a;
    names[actions.len] = "snapshot";
    break :blk @Enum(u16, .exhaustive, &names, &std.simd.iota(u16, names.len));
};

/// One logged change: an action and its arguments, or the whole model
/// after a change no single action expresses (native-format bytes).
pub const Op = blk: {
    @setEvalBranchQuota(100_000);
    var names: [actions.len + 1][]const u8 = undefined;
    var types: [actions.len + 1]type = undefined;
    for (actions, 0..) |a, i| {
        names[i] = a;
        types[i] = Args(a);
    }
    names[actions.len] = "snapshot";
    types[actions.len] = []const u8;
    break :blk @Union(.auto, Tag, &names, &types, &@splat(.{}));
};

pub const Error = Model.Error || native.Error;

/// Applies op `op` to `m`, then solves its constraints, so what they
/// constrain follows (see `constrain`).
pub fn apply(m: *Model, op: Op) Error!void {
    try applyOnly(m, op);
    // Core IDs for what it made, as the first time (`Model.giveIds`).
    _ = try m.giveIds();
    try m.syncLogic();
    try m.syncGeometry();
    // The keys show their sheets, whatever the op changed.
    try m.syncSheets();
    try constrain.solve(m, m.arena.child_allocator, null);
}

pub fn applyOnly(m: *Model, op: Op) Error!void {
    switch (op) {
        .snapshot => |bytes| {
            const next = try native.decodeSnapshot(m.arena.child_allocator, bytes);
            const rev = m.revision;
            m.deinit();
            m.* = next;
            m.revision = rev + 1;
        },
        inline else => |args, tag| {
            const f = @field(Model, @tagName(tag));
            const R = @typeInfo(@TypeOf(f)).@"fn".return_type.?;
            if (@typeInfo(R) == .error_union) {
                _ = try @call(.auto, f, .{m} ++ args);
            } else {
                _ = @call(.auto, f, .{m} ++ args);
            }
        },
    }
}

/// Whether an argument of type `T` is kept naming placed objects by their
/// IDs (`Constraint.namedById`).
fn namesById(comptime T: type) bool {
    return @typeInfo(T) == .@"struct" and @hasDecl(T, "namedById");
}

/// `op` with its arguments copied into `a`.
pub fn copyOp(a: Allocator, op: Op) Error!Op {
    var buf: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer buf.deinit();
    return decodeOp(a, try encodeOp(buf.allocator(), op), null);
}

/// Whether `op`'s arguments hold references to list items or spaces:
/// pointers into one model, which a rebuild frees.
pub fn opHoldsRefs(op: Op) bool {
    return switch (op) {
        inline else => |_, tag| comptime native.holdsItemRefs(@FieldType(Op, @tagName(tag))),
    };
}

/// `op` encoded, its references by ID: the action's name (u16 length,
/// then the name), then its arguments as a gom4z value file
/// (`native.encodeValue`).
fn encodeOp(a: Allocator, op: Op) Error![]const u8 {
    switch (op) {
        inline else => |args, tag| {
            const name = @tagName(tag);
            const value = try native.encodeValue(a, @TypeOf(args), args);
            defer a.free(value);
            const out = try a.alloc(u8, 2 + name.len + value.len);
            std.mem.writeInt(u16, out[0..2], name.len, .little);
            @memcpy(out[2..][0..name.len], name);
            @memcpy(out[2 + name.len ..], value);
            return out;
        },
    }
}

/// `args` decoded, its references made in `m` (none when null: the entry
/// is decoded again against the model it is applied to).
fn decodeOp(a: Allocator, args: []const u8, m: ?*const Model) Error!Op {
    if (args.len < 2) return error.BadFile;
    const n = std.mem.readInt(u16, args[0..2], .little);
    if (args.len < 2 + n) return error.BadFile;
    const name = args[2..][0..n];
    const value = args[2 + n ..];
    inline for (@typeInfo(Op).@"union".field_names, @typeInfo(Op).@"union".field_types) |f, T| {
        if (std.mem.eql(u8, name, f)) return @unionInit(Op, f, try native.decodeValueIn(a, T, value, m));
    }
    return error.UnknownAction;
}

pub const Entry = struct {
    /// When `args` is set, valid only for the model it was last applied to
    /// (`applyEntry` decodes it again).
    op: Op,
    /// `op` encoded, its references by ID, when it holds references to
    /// list items or spaces (`opHoldsRefs`): what the entry is, across
    /// models.
    args: []const u8 = &.{},
    /// Ops of one step share it.
    step: u32,
    /// The op's encoded size: what it costs to keep, for the limits.
    size: u32 = 0,
    /// The IDs the op made, in order (Mnemopyx, 2026-12-13: each ID made
    /// once and kept): given back when it is replayed (`applyEntry`).
    ids: []const core_id.Id = &.{},
    /// How to undo it without replaying the log: the sheet edits that
    /// undo its block (in order of the block's edits; applied in reverse),
    /// and a hash of the model before it, which undo must reach again
    /// (else it replays). Only sheet blocks have one yet.
    undo: ?SheetUndo = null,

    /// Written with its op encoded (`args`): an op holding references
    /// writes them by ID, and reads them in the model it is applied to.
    pub const File = struct {
        args: []const u8,
        step: u32,
        size: u32 = 0,
        ids: []const core_id.Id = &.{},
        undo: ?SheetUndo = null,
    };

    pub fn toFile(e: Entry, a: Allocator) Allocator.Error!File {
        const args = if (e.args.len > 0) e.args else encodeOp(a, e.op) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };
        return .{ .args = args, .step = e.step, .size = e.size, .ids = e.ids, .undo = e.undo };
    }

    pub fn fromFile(f: File, a: Allocator) Error!Entry {
        const op = try decodeOp(a, f.args, null);
        return .{ .op = op, .args = if (opHoldsRefs(op)) f.args else &.{}, .step = f.step, .size = f.size, .ids = f.ids, .undo = f.undo };
    }
};

pub const SheetUndo = struct {
    sheet: model.ObjectId,
    edits: []const SheetEdit,
    before: u64,
};

/// A hash of what `m` saves: two models hashing alike are the same
/// document (what is derived, rebuilt on open, aside).
pub fn modelHash(gpa: Allocator, m: *const Model) Allocator.Error!u64 {
    const bytes = try native.encode(gpa, m);
    defer gpa.free(bytes);
    return std.hash.Wyhash.hash(0, bytes);
}

/// Sheet edits deep-copied into `a`: nothing in them points into a
/// model's arena, which a rebuild frees.
fn copyEdits(a: Allocator, edits: []const SheetEdit) Error![]const SheetEdit {
    var buf: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer buf.deinit();
    const bytes = try native.encodeValue(buf.allocator(), []const SheetEdit, edits);
    return native.decodeValue(a, []const SheetEdit, bytes);
}

fn copyEntry(a: Allocator, e: *Entry) Error!void {
    if (e.args.len > 0) {
        e.args = try a.dupe(u8, e.args);
        e.op = try decodeOp(a, e.args, null);
    } else e.op = try copyOp(a, e.op);
    e.ids = try a.dupe(core_id.Id, e.ids);
    if (e.undo) |*u| u.edits = try copyEdits(a, u.edits);
}

/// Applies logged op `e` (undo's and redo's replay, opening a file) with
/// the IDs it made the first time given back. An op logged before it made
/// IDs makes new ones: kept in the entry (`a` holds them), so they are made
/// once from then on.
pub fn applyEntry(m: *Model, e: *Entry, a: Allocator) Error!void {
    var src: core_id.Source = .{ .gpa = m.arena.child_allocator, .replay = e.ids };
    defer src.deinit();
    const before = core_id.active;
    core_id.active = &src;
    defer core_id.active = before;
    if (e.args.len > 0) e.op = try decodeOp(a, e.args, m);
    try apply(m, e.op);
    if (src.made.items.len > 0) e.ids = try src.used(a);
}

/// How much history is kept. Past either limit the oldest steps are folded
/// into the checkpoint, down to three quarters of it, so folding is
/// occasional rather than on every step.
pub const Limits = struct {
    /// Steps that can be undone.
    steps: usize = 2000,
    /// Bytes the logged ops may take (the checkpoint aside, which folding
    /// cannot shrink).
    bytes: usize = 64 << 20,
};

pub const History = struct {
    gpa: Allocator,
    /// Holds the logged ops' arguments.
    arena: std.heap.ArenaAllocator,
    /// The model the log runs from, as native-format bytes.
    checkpoint: []u8 = &.{},
    /// The app's views of the document, written with each segment (see
    /// `Segment.views`); the app sets it before writing. Not owned.
    views: []const u8 = &.{},
    /// The file is read-only (the owner, 2026-12-04): written with each
    /// segment (`Segment.read_only`), read back from the last intact one.
    /// The app writes such a file only under another name, and that copy
    /// is not read-only.
    read_only: bool = false,
    log: std.ArrayList(Entry) = .empty,
    /// Undone steps, the most recently undone last.
    redo: std.ArrayList(Entry) = .empty,
    next_step: u32 = 1,
    /// The last step's merge key, while ops with it may still join it.
    merge_key: ?u64 = null,
    /// The next joined op starts a new step instead (`beginStep`).
    fresh: bool = false,
    /// Where the log stood when last saved; null when never saved.
    saved: ?Mark = null,
    /// The saved state was folded into the checkpoint, or undone and
    /// replaced: no undo or redo reaches it again.
    saved_lost: bool = false,
    limits: Limits = .{},
    /// Undos done by inverse edits, and by replaying the log (counts for
    /// tests and timing).
    inverse_undos: u32 = 0,
    replayed_undos: u32 = 0,

    /// Where the log stood when the save under way was asked for
    /// (`saveBegun`).
    saving: ?Mark = null,
    /// Shared with the loans out (`lend`); null: none was asked for since
    /// the memory was last given up.
    keep: ?*Keep = null,

    pub const Mark = struct { len: usize, last: u32 };

    /// The checkpoint and the entries' arena, once given up by the history
    /// while a loan still reads them: freed with the last of those.
    const Keep = struct {
        /// The history's own, and each loan's.
        uses: std.atomic.Value(u32) = .init(1),
        gpa: Allocator,
        arena: ?std.heap.ArenaAllocator = null,
        checkpoint: []u8 = &.{},

        fn letGo(k: *Keep) void {
            if (k.uses.fetchSub(1, .acq_rel) != 1) return;
            if (k.arena) |*a| a.deinit();
            k.gpa.free(k.checkpoint);
            k.gpa.destroy(k);
        }
    };

    /// What the history is written from (`prepareWrite`), as it stands: to
    /// be read on another thread while the history goes on. It copies the
    /// list of entries, not what they hold, which never changes.
    pub const Loan = struct {
        keep: *Keep,
        /// The title, the description and the views.
        own: std.heap.ArenaAllocator,
        /// Only for `prepareWrite`.
        h: History,

        pub fn deinit(l: *Loan) void {
            l.keep.letGo();
            l.own.deinit();
        }
    };

    pub fn lend(h: *History) Allocator.Error!Loan {
        const k = h.keep orelse blk: {
            const k = try h.gpa.create(Keep);
            k.* = .{ .gpa = h.gpa };
            h.keep = k;
            break :blk k;
        };
        var own: std.heap.ArenaAllocator = .init(h.gpa);
        errdefer own.deinit();
        const a = own.allocator();
        const c: History = .{
            .gpa = h.gpa,
            .arena = undefined,
            .checkpoint = h.checkpoint,
            .views = try a.dupe(u8, h.views),
            .read_only = h.read_only,
            .log = .fromOwnedSlice(try a.dupe(Entry, h.log.items)),
            .saved = h.saved,
            .saved_lost = h.saved_lost,
        };
        _ = k.uses.fetchAdd(1, .monotonic);
        return .{ .keep = k, .own = own, .h = c };
    }

    /// The checkpoint and the entries' memory given up, to `checkpoint` and
    /// `arena`: freed now, or with the last loan of them.
    fn replaceMemory(h: *History, checkpoint: []u8, arena: std.heap.ArenaAllocator) void {
        if (h.keep) |k| {
            k.arena = h.arena;
            k.checkpoint = h.checkpoint;
            h.keep = null;
            k.letGo();
        } else {
            h.arena.deinit();
            h.gpa.free(h.checkpoint);
        }
        h.checkpoint = checkpoint;
        h.arena = arena;
    }

    pub fn mark(h: *const History) Mark {
        const items = h.log.items;
        return .{ .len = items.len, .last = if (items.len > 0) items[items.len - 1].step else 0 };
    }

    /// Whether there are changes since the last save (or, never saved,
    /// any changes at all). Undoing back to where a save left the log
    /// counts as saved.
    pub fn isDirty(h: *const History) bool {
        if (h.saved_lost) return true;
        const now = h.mark();
        if (h.saved) |s| return !(s.len == now.len and s.last == now.last);
        return now.len != 0;
    }

    /// Records that the log as it stands has been saved.
    pub fn markSaved(h: *History) void {
        h.saved = h.mark();
        h.saved_lost = false;
    }

    /// The document as it stands is being saved: `saveDone` says it was.
    pub fn saveBegun(h: *History) void {
        h.saving = h.mark();
    }

    /// What `saveBegun` marked has been saved; what was done since has not.
    pub fn saveDone(h: *History) void {
        h.saved = h.saving;
        // (Folded into the checkpoint meanwhile: no undo reaches it.)
        h.saved_lost = h.saving == null;
        h.saving = null;
    }

    /// Whether the saved state is the log's first entries: the checkpoint
    /// with them replayed is the document as saved.
    pub fn savedInLog(h: *const History) ?usize {
        if (h.saved_lost) return null;
        // Never saved: what it started from.
        const s = h.saved orelse return 0;
        if (s.len > h.log.items.len) return null;
        const last: u32 = if (s.len > 0) h.log.items[s.len - 1].step else 0;
        return if (last == s.last) s.len else null;
    }

    pub fn init(gpa: Allocator) History {
        return .{ .gpa = gpa, .arena = .init(gpa) };
    }

    pub fn deinit(h: *History) void {
        h.log.deinit(h.gpa);
        h.redo.deinit(h.gpa);
        h.replaceMemory(&.{}, undefined);
        h.* = undefined;
    }


    /// Starts afresh from `m` as it is now: no undo, no redo.
    /// What it holds is given core IDs first (`Model.giveIds`, random:
    /// nothing records them but the checkpoint), so replays from it make
    /// none of their own and every logged op gets back the IDs it made.
    pub fn reset(h: *History, m: *Model) Allocator.Error!void {
        _ = try m.giveIds();
        try m.syncLogic();
        try m.syncGeometry();
        const bytes = try native.encode(h.gpa, m);
        h.replaceMemory(bytes, .init(h.gpa));
        h.log.clearRetainingCapacity();
        h.redo.clearRetainingCapacity();
        h.merge_key = null;
        h.saved = null;
        h.saved_lost = false;
        h.saving = null;
    }

    pub fn canUndo(h: *const History) bool {
        return h.log.items.len > 0;
    }

    pub fn canRedo(h: *const History) bool {
        return h.redo.items.len > 0;
    }

    /// Does action `tag` on `m` with `args`, as a new step, and logs it.
    pub fn do(h: *History, m: *Model, comptime tag: Tag, args: Args(@tagName(tag))) Error!Result(@tagName(tag)) {
        return h.doIn(m, tag, args, .new);
    }

    /// As `do`, joining the step before when it was given the same `key`
    /// (and nothing came between).
    pub fn doMerged(h: *History, m: *Model, key: u64, comptime tag: Tag, args: Args(@tagName(tag))) Error!Result(@tagName(tag)) {
        return h.doIn(m, tag, args, .{ .merge = key });
    }

    /// As `do`, as part of the step before (or of the checkpoint, when
    /// there is none): a consequence of the last edit, not an edit itself.
    pub fn join(h: *History, m: *Model, comptime tag: Tag, args: Args(@tagName(tag))) Error!Result(@tagName(tag)) {
        return h.doIn(m, tag, args, .join);
    }

    /// Lets ops given `key` next join the last step, as if it had been
    /// done with that key: a new label, then typing into it, are one step.
    pub fn mergeAs(h: *History, key: u64) void {
        if (h.log.items.len > 0 and h.redo.items.len == 0) h.merge_key = key;
    }

    /// Makes the next op a new step even when it is joined, so that a
    /// sequence of joined ops (written to join whatever step is current)
    /// can be one step of its own when a person asks for it.
    pub fn beginStep(h: *History) void {
        h.fresh = true;
    }

    pub const Mode = union(enum) { new, merge: u64, join };

    pub fn doIn(h: *History, m: *Model, comptime tag: Tag, args: Args(@tagName(tag)), mode: Mode) Error!Result(@tagName(tag)) {
        const f = @field(Model, @tagName(tag));
        const R = @typeInfo(@TypeOf(f)).@"fn".return_type.?;
        // The IDs it makes, recorded with it.
        var src: core_id.Source = .{ .gpa = h.gpa };
        defer src.deinit();
        const before = core_id.active;
        core_id.active = &src;
        defer core_id.active = before;
        // A sheet block: the edits undoing it, and the model it undoes to.
        var sink: model.SheetUndoSink = .{};
        const sheet_block = tag == .applySheetBlock;
        const hash_before: u64 = if (sheet_block) try modelHash(h.gpa, m) else 0;
        if (sheet_block) model.sheet_undo = &sink;
        defer if (sheet_block) {
            model.sheet_undo = null;
        };
        const result = if (@typeInfo(R) == .error_union) try @call(.auto, f, .{m} ++ args) else @call(.auto, f, .{m} ++ args);
        // Core IDs for what it made (recorded with it), the keys show
        // their sheets, and what constraints hold follows, as replaying
        // the op does.
        _ = try m.giveIds();
        try m.syncLogic();
        try m.syncGeometry();
        try m.syncSheets();
        try constrain.solve(m, h.gpa, null);
        core_id.active = before;
        // The arguments, copied: what the caller passed may not outlive it.
        var plain: std.heap.ArenaAllocator = .init(h.gpa);
        defer plain.deinit();
        var kept: Args(@tagName(tag)) = args;
        inline for (@typeInfo(@TypeOf(kept)).@"struct".field_names) |arg| {
            // Placed objects named by their IDs: a reference to one would
            // hold a copy of it.
            const F = @TypeOf(@field(kept, arg));
            if (comptime namesById(F)) @field(kept, arg) = try @field(kept, arg).namedById(plain.allocator());
        }
        const bytes = try native.encodeValue(h.gpa, Args(@tagName(tag)), kept);
        defer h.gpa.free(bytes);
        const copy = try native.decodeValueIn(h.arena.allocator(), Args(@tagName(tag)), bytes, m);
        try h.record(@unionInit(Op, @tagName(tag), copy), @intCast(bytes.len), mode);
        const last = &h.log.items[h.log.items.len - 1];
        if (src.made.items.len > 0) last.ids = try h.arena.allocator().dupe(core_id.Id, src.made.items);
        if (sheet_block and sink.sheet != .none) last.undo = .{
            .sheet = sink.sheet,
            .edits = try copyEdits(h.arena.allocator(), sink.edits),
            .before = hash_before,
        };
        return result;
    }

    /// Takes in what `other` logged, done in a copy of the model, as one
    /// new step: `m` is that copy, in the model's place now.
    pub fn adopt(h: *History, m: *Model, other: *const History) Error!void {
        if (other.log.items.len == 0) return;
        const al = h.arena.allocator();
        // All of it copied before any is logged.
        const entries = try h.gpa.alloc(Entry, other.log.items.len);
        defer h.gpa.free(entries);
        var scratch: std.heap.ArenaAllocator = .init(h.gpa);
        defer scratch.deinit();
        for (other.log.items, entries) |e, *to| {
            const args = try al.dupe(u8, if (e.args.len > 0) e.args else try encodeOp(scratch.allocator(), e.op));
            const op = try decodeOp(al, args, m);
            to.* = .{ .op = op, .args = if (opHoldsRefs(op)) args else &.{}, .step = 0, .size = e.size, .ids = try al.dupe(core_id.Id, e.ids) };
        }
        try h.log.ensureUnusedCapacity(h.gpa, entries.len);
        const step = h.newStep();
        for (entries) |*e| e.step = step;
        h.log.appendSliceAssumeCapacity(entries);
        h.redo.clearRetainingCapacity();
        h.merge_key = null;
        h.fresh = false;
        try h.keepToLimits();
    }

    /// Logs the model as it is now, after a change made outside any single
    /// action, as a new step.
    pub fn snapshot(h: *History, m: *const Model) Error!void {
        const bytes = try native.encode(h.arena.allocator(), m);
        try h.record(.{ .snapshot = bytes }, @intCast(bytes.len), .new);
    }

    fn argsOf(h: *History, op: Op) Error![]const u8 {
        return if (opHoldsRefs(op)) encodeOp(h.arena.allocator(), op) else &.{};
    }

    pub fn record(h: *History, op: Op, size: u32, mode_in: Mode) Error!void {
        const mode: Mode = if (h.fresh) .new else mode_in;
        h.fresh = false;
        if (mode == .join and h.log.items.len == 0) {
            // Nothing to join: it becomes part of the checkpoint, which the
            // caller's model already shows. (Rebuilt lazily by the caller's
            // next reset; replay applies it again from the log otherwise.)
            try h.log.append(h.gpa, .{ .op = op, .args = try h.argsOf(op), .step = 0, .size = size });
            return;
        }
        const step = switch (mode) {
            .join => h.log.items[h.log.items.len - 1].step,
            .merge => |key| if (h.merge_key == key and h.log.items.len > 0 and h.redo.items.len == 0) h.log.items[h.log.items.len - 1].step else h.newStep(),
            .new => h.newStep(),
        };
        if (mode != .join) {
            h.redo.clearRetainingCapacity();
            h.merge_key = if (mode == .merge) mode.merge else null;
        }
        try h.log.append(h.gpa, .{ .op = op, .args = try h.argsOf(op), .step = step, .size = size });
        if (mode != .join) try h.keepToLimits();
    }

    /// Steps in the log that can be undone (not those joined to the
    /// checkpoint).
    pub fn stepCount(h: *const History) usize {
        var n: usize = 0;
        var last: u32 = 0;
        for (h.log.items) |e| {
            if (e.step != 0 and e.step != last) n += 1;
            last = e.step;
        }
        return n;
    }

    /// What the logged and undone ops take, in their encoded size.
    pub fn logBytes(h: *const History) usize {
        var n: usize = 0;
        for (h.log.items) |e| n += e.size;
        for (h.redo.items) |e| n += e.size;
        return n;
    }

    /// Folds the oldest steps into the checkpoint while either limit is
    /// passed, down to three quarters of it; the last step always stays.
    pub fn keepToLimits(h: *History) Error!void {
        var steps = h.stepCount();
        var bytes = h.logBytes();
        if (steps <= h.limits.steps and bytes <= h.limits.bytes) return;
        const keep_steps = h.limits.steps * 3 / 4;
        const keep_bytes = h.limits.bytes * 3 / 4;
        const items = h.log.items;
        var n: usize = 0;
        while (n < items.len) {
            const step = items[n].step;
            var end = n;
            var run: usize = 0;
            while (end < items.len and items[end].step == step) : (end += 1) run += items[end].size;
            if (end == items.len) break;
            if (step != 0 and steps <= keep_steps and bytes <= keep_bytes) break;
            n = end;
            if (step != 0) steps -= 1;
            bytes -= run;
        }
        if (n > 0) try h.fold(n);
    }

    /// Folds the log's first `n` entries into the checkpoint: they can no
    /// longer be undone. The file must then be written whole.
    pub fn fold(h: *History, n: usize) Error!void {
        var m = try native.decode(h.gpa, h.checkpoint);
        defer m.deinit();
        for (h.log.items[0..n]) |*e| try applyEntry(&m, e, h.arena.allocator());
        const bytes = try native.encode(h.gpa, &m);
        errdefer h.gpa.free(bytes);
        // What stays, copied into a fresh arena, so what was folded is
        // freed.
        var arena: std.heap.ArenaAllocator = .init(h.gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        for (h.log.items[n..]) |*e| try copyEntry(a, e);
        for (h.redo.items) |*e| try copyEntry(a, e);
        h.replaceMemory(bytes, arena);
        if (h.saved != null) {
            h.saved = marked(h.saved.?, n);
            if (h.saved == null) h.saved_lost = true;
        }
        if (h.saving) |s| h.saving = marked(s, n);
        std.mem.copyForwards(Entry, h.log.items, h.log.items[n..]);
        h.log.shrinkRetainingCapacity(h.log.items.len - n);
    }

    /// Mark `s` once the log's first `n` entries are folded away; null when
    /// it was among them.
    fn marked(s: Mark, n: usize) ?Mark {
        if (s.len < n) return null;
        return .{ .len = s.len - n, .last = if (s.len == n) 0 else s.last };
    }

    /// Folds the whole log into the checkpoint and drops the redo: the
    /// document as it is, with no history.
    pub fn compact(h: *History) Error!void {
        // Always written again, even with no steps to fold: the checkpoint
        // then sheds what the format no longer keeps (`_saved`).
        try h.fold(h.log.items.len);
        h.redo.clearRetainingCapacity();
        h.merge_key = null;
    }

    pub fn newStep(h: *History) u32 {
        defer h.next_step += 1;
        return h.next_step;
    }

    /// Undoes the last step: `m` becomes the checkpoint with every step
    /// before it replayed. Returns false when there is nothing to undo.
    pub fn undo(h: *History, m: *Model) Error!bool {
        const items = h.log.items;
        if (items.len == 0) return false;
        const step = items[items.len - 1].step;
        // Step 0 (joined to the checkpoint) is never undone on its own.
        if (step == 0) return false;
        var first = items.len;
        while (first > 0 and items[first - 1].step == step) first -= 1;
        try h.redo.appendSlice(h.gpa, items[first..]);
        h.log.shrinkRetainingCapacity(first);
        h.merge_key = null;
        const step_entries = h.redo.items[h.redo.items.len - (items.len - first) ..];
        if (try undoByInverse(h, m, step_entries)) {
            h.inverse_undos += 1;
        } else {
            h.replayed_undos += 1;
            try h.rebuild(m);
        }
        return true;
    }

    /// Undoes `step` on `m` by its entries' inverse edits, without
    /// replaying the log (Mnemopyx, 2026-12-13: undo by inverse actions).
    /// True when `m` is then the model as it was before the step (its
    /// hash); false (`m` perhaps part undone) when an entry has no
    /// inverse or what the sheets drive did not come back the same, and
    /// the caller rebuilds.
    fn undoByInverse(h: *History, m: *Model, step: []const Entry) Error!bool {
        for (step) |e| if (e.undo == null) return false;
        const al = m.arena.allocator();
        {
            m.sheet_hold += 1;
            defer m.sheet_hold -= 1;
            var i = step.len;
            while (i > 0) {
                i -= 1;
                const u = step[i].undo.?;
                const sh = m.sheetById(u.sheet) catch return false;
                const edits = try copyEdits(al, u.edits);
                var k = edits.len;
                while (k > 0) {
                    k -= 1;
                    _ = sheet_edit.apply(sh, al, edits[k], null) catch return false;
                }
            }
        }
        try m.syncSheets();
        try constrain.solve(m, h.gpa, null);
        m.revision += 1;
        return try modelHash(h.gpa, m) == step[0].undo.?.before;
    }

    /// Redoes the step undone last. Returns false when there is none.
    pub fn redoStep(h: *History, m: *Model) Error!bool {
        const items = h.redo.items;
        if (items.len == 0) return false;
        const step = items[items.len - 1].step;
        var first = items.len;
        while (first > 0 and items[first - 1].step == step) first -= 1;
        for (items[first..]) |*e| try applyEntry(m, e, h.arena.allocator());
        try h.log.appendSlice(h.gpa, items[first..]);
        h.redo.shrinkRetainingCapacity(first);
        h.merge_key = null;
        return true;
    }

    /// The document as the log makes it, the checkpoint and every logged
    /// step after it: the one it is the log of, unless that was changed by
    /// other than an action, which undo would then lose. (For tests: with
    /// many steps, slow.)
    pub fn replayed(h: *History, gpa: Allocator) Error!Model {
        var m = try native.decode(gpa, h.checkpoint);
        errdefer m.deinit();
        for (h.log.items) |*e| try applyEntry(&m, e, h.arena.allocator());
        return m;
    }

    /// `m` rebuilt: the checkpoint, then the log replayed.
    pub fn rebuild(h: *History, m: *Model) Error!void {
        const rev = m.revision;
        var next = try native.decode(m.arena.child_allocator, h.checkpoint);
        errdefer next.deinit();
        for (h.log.items) |*e| try applyEntry(&next, e, h.arena.allocator());
        m.deinit();
        m.* = next;
        // A new revision, so whatever caches the model's layout redoes it.
        m.revision = rev + 1;
    }
};

const testing = std.testing;

test "undo restores, redo reapplies, and a new step drops the redo" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 200);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const li = try h.do(&m, .addArt, .{ c, .{ .name = "A", .at = .{ .x = 1, .y = 2 }, .shapes = &.{} } });
    try h.do(&m, .moveArt, .{ c, li, .{ .x = 3, .y = 3 } });
    try testing.expectEqual(3, m.panels.items[c].content.art.items[0].at.x);
    // Undo the move, then the art.
    try testing.expect(try h.undo(&m));
    try testing.expectEqual(1, m.panels.items[c].content.art.items[0].at.x);
    try testing.expect(try h.undo(&m));
    try testing.expectEqual(0, m.panels.items[c].content.art.items.len);
    try testing.expect(!try h.undo(&m));
    // Redo both, IDs and all.
    try testing.expect(try h.redoStep(&m));
    try testing.expect(try h.redoStep(&m));
    try testing.expectEqual(3, m.panels.items[c].content.art.items[0].at.x);
    // Undo once, then a new edit: the redo is gone.
    _ = try h.undo(&m);
    try h.do(&m, .moveArt, .{ c, 0, .{ .x = 5, .y = 5 } });
    try testing.expect(!h.canRedo());
    try testing.expectEqual(5, m.panels.items[c].content.art.items[0].at.x);
}

test "a sketch is drawn and constrained through the history, and saves and reopens" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    const c: model.Parent = .{ .space = try m.startCanvas(.mm) };
    _ = c;
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const si = try h.do(&m, .addSketch, .{ 0, "Sketch 1", .{ .x = 10, .y = 20 } });
    const seg = try h.do(&m, .editSketch, .{ si, .{ .segment = .{ .a = .{ .x = 0.2, .y = 0.1 }, .b = .{ .x = 9, .y = 1 } } } });
    _ = try h.do(&m, .editSketch, .{ si, .{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = seg, .role = .start }, .{ .geom = model.sketch_.origin } } } } } });
    _ = try h.do(&m, .editSketch, .{ si, .{ .constrain = .{ .kind = .{ .horizontal = .{ .geom = seg } } } } });
    _ = try h.do(&m, .editSketch, .{ si, .{ .constrain = .{ .kind = .{ .distance = .{ .a = .{ .geom = seg, .role = .start }, .b = .{ .geom = seg, .role = .end }, .value = 12 } }, .name = "len" } } });
    const sk = &m.sketches.items[0].sketch;
    try testing.expectApproxEqAbs(@as(f64, 12), (try sk.point(.{ .geom = seg, .role = .end })).x, 1e-9);
    // Undo the length: the segment keeps its solved place, and redo sets it.
    try testing.expect(try h.undo(&m));
    try testing.expectEqual(@as(usize, 2), m.sketches.items[0].sketch.constraints.items.len);
    try testing.expect(try h.redoStep(&m));
    try testing.expectEqual(@as(usize, 3), m.sketches.items[0].sketch.constraints.items.len);
    // Saved and read back: the same sketch, which solves the same.
    const bytes = try native.encode(gpa, &m);
    defer gpa.free(bytes);
    var back = try native.decode(gpa, bytes);
    defer back.deinit();
    const bk = back.sketches.items[0];
    try testing.expectEqualStrings("Sketch 1", m.nameOf(bk));
    try testing.expectEqual(@as(f64, 10), back.posOf(back.spaces.items[0].sketch_views.items[0]).x);
    try testing.expectEqualStrings("len", bk.sketch.constraints.items[2].name);
    _ = try back.editSketch(0, .{ .value = .{ .c = 2, .value = 15 } });
    try testing.expectApproxEqAbs(@as(f64, 15), (try bk.sketch.point(.{ .geom = seg, .role = .end })).x, 1e-9);
    // A parameter drives the length by expression, through the history,
    // and both reload.
    _ = try h.do(&m, .editSketch, .{ si, .{ .param = .{ .name = "w", .expr = "20" } } });
    _ = try h.do(&m, .editSketch, .{ si, .{ .expr = .{ .c = 2, .text = "w / 2" } } });
    try testing.expectApproxEqAbs(@as(f64, 10), (try m.sketches.items[0].sketch.point(.{ .geom = seg, .role = .end })).x, 1e-9);
    const bytes2 = try native.encode(gpa, &m);
    defer gpa.free(bytes2);
    var back2 = try native.decode(gpa, bytes2);
    defer back2.deinit();
    try testing.expectEqualStrings("w / 2", back2.sketches.items[0].sketch.constraints.items[2].expr);
    try testing.expectEqualStrings("w", back2.sketches.items[0].sketch.params.items[0].name);
    try testing.expect(try h.undo(&m));
    try testing.expectEqual(@as(usize, 0), m.sketches.items[0].sketch.constraints.items[2].expr.len);
}

test "core IDs: made once by the action that makes an object, the same after undo and redo, new for a copy" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    _ = try h.do(&m, .addSketchSpace, .{"A"});
    _ = try h.do(&m, .addSketchSpace, .{"B"});
    const n = m.spaces.items.len;
    const ua = m.spaces.items[n - 2].id;
    const ub = m.spaces.items[n - 1].id;
    try testing.expect(ua != .none and ub != .none and ua != ub);
    try testing.expect(m.spaces.items[n - 1].layers.items[0].id != .none);
    // Undone (the model replayed from the checkpoint) and redone: the
    // same IDs.
    try testing.expect(try h.undo(&m));
    try testing.expectEqual(ua, m.spaces.items[n - 2].id);
    try testing.expect(try h.redoStep(&m));
    try testing.expectEqual(ub, m.spaces.items[n - 1].id);
    // A copy sharing one gets its own.
    _ = try m.adopt("spaces", m.spaces.items[n - 2].*);
    try testing.expect(try m.giveIds());
    try testing.expect(m.spaces.items[n].id != ua);
    try testing.expectEqual(ua, m.spaces.items[n - 2].id);
}

test "the document's spaces on core Spaces: layers in order, every object on its layer" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 100);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const ci = m.canvasIndex().?;
    const li = try h.do(&m, .addLayer, .{ ci, "Top" });
    const top = m.spaces.items[ci].layers.items[li];
    try h.do(&m, .setPanelLayer, .{ c, top.id });
    const sp = m.spaces.items[ci];
    const layers = m.logic.s.layersOf(sp.id).?;
    try testing.expectEqual(sp.layers.items.len, layers.len());
    for (sp.layers.items, 0..) |l, i| try testing.expectEqual(l.id, layers.at(@intCast(i)));
    try testing.expectEqual(top.id, m.logic.s.layerOf(m.panels.items[c].id).?);
    try testing.expectEqual(sp.id, m.logic.s.spaceOf(m.panels.items[c].id).?);
    try testing.expectEqual(.panels, m.logic.s.kindOf(m.panels.items[c].id).?);
    try m.logic.s.verify();
    // Written and read back: the layer from the saved logical spaces (the
    // panel's own field is not written).
    {
        const bytes = try native.encode(gpa, &m);
        defer gpa.free(bytes);
        var back = try native.decode(gpa, bytes);
        defer back.deinit();
        try testing.expectEqual(top.id, back.panelLayer(c));
        try testing.expect(back.logic.s.eql(&m.logic.s));
    }
    // A layer moved down: the store's order, and the list's from it.
    _ = try h.do(&m, .moveLayer, .{ ci, li, false });
    {
        const sp2 = m.spaces.items[ci];
        const ls = m.logic.s.layersOf(sp2.id).?;
        for (sp2.layers.items, 0..) |l, i| try testing.expectEqual(l.id, ls.at(@intCast(i)));
        try testing.expectEqual(top.id, ls.at(@intCast(li - 1)));
    }
    _ = try h.undo(&m);
    // A panel removed leaves the store.
    const gone_uid = m.panels.items[c].id;
    try h.do(&m, .removePanel, .{c});
    try testing.expect(m.logic.s.kindOf(gone_uid) == null);
    try m.logic.s.verify();
    _ = try h.undo(&m);
    // Undone: the panel back on the base layer.
    try testing.expect(try h.undo(&m));
    const base = m.spaces.items[ci].layers.items[m.spaces.items[ci].layerIndex(.none).?].id;
    try testing.expectEqual(base, m.logic.s.layerOf(m.panels.items[c].id).?);
}

test "ops with one merge key make one step; joined ops undo with their step; snapshots replay" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 200);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    _ = try h.do(&m, .addArt, .{ c, .{ .name = "N", .at = .{ .x = 0, .y = 0 }, .shapes = &.{} } });
    // Five nudges of one piece of art: one step.
    for (1..6) |i| try h.doMerged(&m, 42, .moveArt, .{ c, 0, .{ .x = @floatFromInt(i), .y = 0 } });
    try testing.expectEqual(5, m.panels.items[c].content.art.items[0].at.x);
    _ = try h.undo(&m);
    try testing.expectEqual(0, m.panels.items[c].content.art.items[0].at.x);
    // A joined op goes with the step before.
    try h.do(&m, .moveArt, .{ c, 0, .{ .x = 9, .y = 0 } });
    try h.join(&m, .setArtWrap, .{ c, 0, .none, 0 });
    _ = try h.undo(&m);
    try testing.expectEqual(0, m.panels.items[c].content.art.items[0].at.x);
    try testing.expectEqual(model.Wrap.ink, m.panels.items[c].content.art.items[0].wrap);
    // A change made directly, logged as a snapshot: undone and redone.
    _ = try m.addFrame("Direct", null);
    try h.snapshot(&m);
    try testing.expectEqual(2, m.spaces.items.len);
    _ = try h.undo(&m);
    try testing.expectEqual(1, m.spaces.items.len);
    _ = try h.redoStep(&m);
    try testing.expectEqual(2, m.spaces.items.len);
}

test "every action named has a model function" {
    inline for (actions) |a| _ = @field(Model, a);
}

test "a keypad grid: holes, legends and keys bound to its points, keys on a part that follows it" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const plate = try h.do(&m, .placePanel, .{ "Plate", model.Face{ .space = m.spaceRef(0), .w = model.measure.mm(140), .h = model.measure.mm(60) }, .{ .x = 0, .y = 0 } });
    const keys = try h.do(&m, .placePanel, .{ "Keys", model.Face{ .space = m.spaceRef(0), .w = model.measure.mm(140), .h = model.measure.mm(60) }, .{ .x = 0, .y = 100 } });
    const key_proto = try h.do(&m, .addPrototype, .{ "Key", model.PrototypeSpec{ .tracks = &.{.{ .name = "top", .alignment = .centre }} } });
    const legend_proto = try h.do(&m, .addPrototype, .{ "Legend", model.PrototypeSpec{ .tracks = &.{.{ .name = "f", .alignment = .centre }} } });
    // 10 columns by 4 rows, 13 mm apart across and 12 down.
    const g = try h.do(&m, .addGrid, .{ .{ .panel = plate }, .{ .x = 10, .y = 50 }, model.GridShape{ .cols = 10, .rows = 4, .pitch_x = model.measure.mm(13), .pitch_y = model.measure.mm(12) } });
    const holes = try h.do(&m, .addStamp, .{ .{ .panel = plate }, g, model.Stamp{ .name = "Holes", .prototype = m.protoRef(key_proto), .role = .hole, .w = measure.mm(10), .h = measure.mm(8) } });
    const legends = try h.do(&m, .addStamp, .{ .{ .panel = plate }, g, model.Stamp{ .name = "Legends", .prototype = m.protoRef(legend_proto), .role = .legend, .w = measure.mm(11), .h = measure.mm(3), .offset = .{ .x = 0, .y = 6 } } });
    // A prototype a stamp uses stays, even with no instances made yet; the
    // stamp keeps naming it, not whatever comes to sit where it was.
    const early = try h.do(&m, .addPrototype, .{ "Early", model.PrototypeSpec{} });
    const spare = try h.do(&m, .addPrototype, .{ "Spare", model.PrototypeSpec{} });
    const empty = try h.do(&m, .addStamp, .{ .{ .panel = plate }, g, model.Stamp{ .name = "Empty", .prototype = m.protoRef(spare), .w = measure.mm(5), .h = measure.mm(5) } });
    try testing.expectError(error.PrototypeInUse, m.removePrototype(spare));
    try h.do(&m, .removePrototype, .{early});
    try testing.expectEqual(spare, model.refId(m.panels.items[plate].content.grids.items[g].stamps.items[empty].prototype));
    try testing.expectEqualStrings("Spare", m.nameOf(m.proto(spare)));
    try h.do(&m, .removeStamp, .{ .{ .panel = plate }, g, empty });
    try testing.expectEqual(@as(usize, 40), try h.do(&m, .fillGrid, .{ .{ .panel = plate }, g, holes }));
    try testing.expectEqual(@as(usize, 40), try h.do(&m, .fillGrid, .{ .{ .panel = plate }, g, legends }));
    // The keys: a part whose grid follows the plate's.
    const plate_grid = m.panels.items[plate].content.grids.items[g].id;
    const kg = try h.do(&m, .addLinkedGrid, .{ .{ .panel = keys }, .{ .x = 10, .y = 50 }, plate_grid });
    const caps = try h.do(&m, .addStamp, .{ .{ .panel = keys }, kg, model.Stamp{ .name = "Keys", .prototype = m.protoRef(key_proto), .w = measure.mm(9), .h = measure.mm(7) } });
    _ = try h.do(&m, .fillGrid, .{ .{ .panel = keys }, kg, caps });
    // ENTER: column 5, rows 2 and 3, on both grids.
    const enter_hole = m.instanceAt(.{ .panel = plate }, g, m.panels.items[plate].content.grids.items[g].stamps.items[holes].id, 5, 2).?;
    try h.do(&m, .setInstanceSpan, .{ .{ .panel = plate }, g, enter_hole, 1, 2 });
    const enter_key = m.instanceAt(.{ .panel = keys }, kg, m.panels.items[keys].content.grids.items[kg].stamps.items[caps].id, 5, 2).?;
    try h.do(&m, .setInstanceSpan, .{ .{ .panel = keys }, kg, enter_key, 1, 2 });
    try testing.expectEqual(@as(usize, 79), m.panels.items[plate].content.grids.items[g].instances.items.len);
    const eb = m.instanceBox(.{ .panel = plate }, g, m.instanceAt(.{ .panel = plate }, g, m.panels.items[plate].content.grids.items[g].stamps.items[holes].id, 5, 3).?).?;
    try testing.expectApproxEqAbs(@as(f64, 8 + 12), eb.height(), 1e-9);
    // Its centre is between rows 2 and 3.
    try testing.expectApproxEqAbs(@as(f64, 50 - 2.5 * 12), (eb.y0 + eb.y1) / 2, 1e-9);
    try testing.expectApproxEqAbs(@as(f64, 10 + 5 * 13), (eb.x0 + eb.x1) / 2, 1e-9);

    // Dragged over points: one instance spanning them, keeping the labels
    // of the first that lay there.
    const k00 = m.panels.items[keys].content.grids.items[kg].instances.items[0].tile;
    try m.setTrackText(model.refId(k00), "top", "ON");
    const before = m.panels.items[keys].content.grids.items[kg].instances.items.len;
    const wide = try h.do(&m, .placeInstance, .{ .{ .panel = keys }, kg, caps, 0, 0, 2, 1 });
    try testing.expectEqual(model.refId(k00), wide);
    try testing.expectEqual(before - 1, m.panels.items[keys].content.grids.items[kg].instances.items.len);
    try testing.expect(try h.undo(&m));
    try testing.expectEqual(before, m.panels.items[keys].content.grids.items[kg].instances.items.len);

    // Stretching the plate's grid moves the holes, the legends and the
    // keys on the other part together.
    try h.do(&m, .setGridShape, .{ .{ .panel = plate }, g, model.GridShape{ .cols = 10, .rows = 4, .pitch_x = model.measure.mm(13), .pitch_y = model.measure.mm(12), .stretch_x = 1.1 }, .leave });
    const hole9 = m.instanceAt(.{ .panel = plate }, g, m.panels.items[plate].content.grids.items[g].stamps.items[holes].id, 9, 0).?;
    const key9 = m.instanceAt(.{ .panel = keys }, kg, m.panels.items[keys].content.grids.items[kg].stamps.items[caps].id, 9, 0).?;
    const hb = m.instanceBox(.{ .panel = plate }, g, hole9).?;
    const kb = m.instanceBox(.{ .panel = keys }, kg, key9).?;
    try testing.expectApproxEqAbs(@as(f64, 10 + 9 * 13 * 1.1), (hb.x0 + hb.x1) / 2, 1e-9);
    try testing.expectApproxEqAbs((hb.x0 + hb.x1) / 2, (kb.x0 + kb.x1) / 2, 1e-9);
    // A legend sits above its hole, in line with it.
    const leg9 = m.instanceBox(.{ .panel = plate }, g, m.instanceAt(.{ .panel = plate }, g, m.panels.items[plate].content.grids.items[g].stamps.items[legends].id, 9, 0).?).?;
    try testing.expectApproxEqAbs((hb.x0 + hb.x1) / 2, (leg9.x0 + leg9.x1) / 2, 1e-9);
    try testing.expect(leg9.y0 > hb.y1);

    // One column fewer: left in place, the last column's holes keep their
    // places, unbound; the keys' grid follows and its keys are left too.
    try h.do(&m, .setGridShape, .{ .{ .panel = plate }, g, model.GridShape{ .cols = 9, .rows = 4, .pitch_x = model.measure.mm(13), .pitch_y = model.measure.mm(12), .stretch_x = 1.1 }, .leave });
    const left = m.panels.items[plate].content.grids.items[g].instances.items[hole9];
    try testing.expect(left.loose != null);
    try testing.expectApproxEqAbs((hb.x0 + hb.x1) / 2, left.loose.?.x, 1e-9);
    try testing.expect(m.panels.items[keys].content.grids.items[kg].instances.items[key9].loose != null);
    try testing.expectEqual(@as(u32, 9), m.gridShape(.{ .panel = keys }, kg).cols);
    // Undone, and done again removing them instead.
    try testing.expect(try h.undo(&m));
    try testing.expectEqual(@as(u32, 10), m.gridShape(.{ .panel = keys }, kg).cols);
    try h.do(&m, .setGridShape, .{ .{ .panel = plate }, g, model.GridShape{ .cols = 9, .rows = 4, .pitch_x = model.measure.mm(13), .pitch_y = model.measure.mm(12), .stretch_x = 1.1 }, .remove });
    try testing.expectEqual(@as(usize, 79 - 8), m.panels.items[plate].content.grids.items[g].instances.items.len);
    try testing.expectEqual(@as(usize, 39 - 4), m.panels.items[keys].content.grids.items[kg].instances.items.len);

    // Placed: the holes are cut through the plate's outline; legends have
    // no shapes; key labels sit on the keys.
    const key0 = m.panels.items[keys].content.grids.items[kg].instances.items[0].tile;
    try m.setTrackText(model.refId(key0), "top", "x");
    const place = @import("place.zig");
    var labels: place.Labels = .init(gpa, &.{});
    defer labels.deinit();
    var placed = try place.solve(gpa, &m, .{ .panel = plate }, &labels);
    defer placed.deinit();
    try testing.expect(placed.edge != null);
    var cut: usize = 0;
    for (placed.tiles) |t| {
        if (t.grid == .hole) cut += 1;
        if (t.grid == .legend) try testing.expectEqual(@as(usize, 0), t.shapes.len);
    }
    try testing.expectEqual(@as(usize, 4 * 9 - 1), cut);

    // Saved and read back.
    const bytes = try native.encode(gpa, &m);
    defer gpa.free(bytes);
    var back = try native.decode(gpa, bytes);
    defer back.deinit();
    try testing.expectEqual(plate_grid, model.refId(back.panels.items[keys].content.grids.items[kg].link));
    const back_enter = back.instanceAt(.{ .panel = plate }, g, back.panels.items[plate].content.grids.items[g].stamps.items[holes].id, 5, 3).?;
    try testing.expectEqual(@as(u32, 2), back.panels.items[plate].content.grids.items[g].instances.items[back_enter].rows);
    try testing.expectEqual(model.GridRole.legend, back.panels.items[plate].content.grids.items[g].stamps.items[legends].role);
}

test "an op naming a sketch by reference: undo and redo rebuild the model, the reference follows" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const si = try h.do(&m, .addSketch, .{ 0, "Sketch 1", .{ .x = 10, .y = 20 } });
    const id = m.sketches.items[si].id;
    var p: model.Face = .{ .w = model.measure.mm(30), .h = model.measure.mm(20) };
    p.sketch = space_list.refTo(model.SketchItem, m.sketches.items[si]);
    const pi = try h.do(&m, .placePanel, .{ "Holes", p, .{ .x = 0, .y = 0 } });
    try testing.expect(h.log.items[h.log.items.len - 1].args.len > 0);
    try testing.expectEqual(id, model.refId(m.panels.items[pi].sketch));
    try testing.expect(try h.undo(&m));
    try testing.expect(try h.redoStep(&m));
    // The model was made again: the reference is to its sketch.
    try testing.expect(space_list.deref(model.SketchItem, m.panels.items[pi].sketch).? == m.sketches.items[si]);
    try testing.expect(try h.undo(&m));
    try testing.expect(try h.undo(&m));
    try testing.expect(try h.redoStep(&m));
    try testing.expect(try h.redoStep(&m));
    try testing.expect(space_list.deref(model.SketchItem, m.panels.items[pi].sketch).? == m.sketches.items[si]);
    try testing.expectEqual(id, model.refId(m.panels.items[pi].sketch));
    // Written as a file's log would hold it, and read back: by ID.
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const f = try h.log.items[h.log.items.len - 1].toFile(arena.allocator());
    const e = try Entry.fromFile(f, arena.allocator());
    try testing.expectEqualSlices(u8, f.args, e.args);
}

/// The nested objects (`space_list.Children`) and the references to them
/// in an action's arguments: `held` and `named` by their data's type.
fn nested(comptime T: type, comptime d: usize, held: anytype, named: anytype) !void {
    @setEvalBranchQuota(10_000_000);
    if (d > 9) return;
    switch (@typeInfo(T)) {
        .@"struct" => |s| {
            if (comptime @hasDecl(T, "Elem") and @hasDecl(T, "Slice")) {
                try held.put(@typeName(T.Elem), {});
                return nested(T.Elem, d + 1, held, named);
            }
            if (comptime @hasDecl(T, "gom_ref_target")) {
                inline for (space_list.child_classes) |C| if (comptime T.gom_ref_target == C) try named.put(@typeName(C.Data), {});
                return;
            }
            // Kept naming what it holds by ID (`namesById`).
            if (comptime namesById(T)) return;
            inline for (s.field_types) |F| try nested(F, d + 1, held, named);
        },
        .optional => |o| try nested(o.child, d + 1, held, named),
        .pointer => |p| if (p.size == .slice) try nested(p.child, d + 1, held, named),
        .array => |x| try nested(x.child, d + 1, held, named),
        .@"union" => |u| inline for (u.field_types) |F| try nested(F, d + 1, held, named),
        else => {},
    }
}

test "a nested object an action names is held by it too, or written by ID (Model.named_children)" {
    @setEvalBranchQuota(10_000_000);
    const Set = std.StringHashMap(void);
    inline for (@typeInfo(Op).@"union".field_names, @typeInfo(Op).@"union".field_types) |f, T| {
        var held: Set = .init(testing.allocator);
        defer held.deinit();
        var named: Set = .init(testing.allocator);
        defer named.deinit();
        try nested(T, 0, &held, &named);
        inline for (space_list.child_classes) |C| {
            const n = @typeName(C.Data);
            const by_id = comptime Model.isNamedChild(C.Data);
            // Named, but neither held nor written by ID: done again, the
            // action would name a copy of it.
            const copied = named.contains(n) and !held.contains(n) and !by_id;
            // Held, but written by ID: done again, it would be missing.
            const lost = held.contains(n) and by_id;
            if (copied or lost) {
                std.debug.print("{s}: {s} {s}\n", .{ f, n, if (lost) "held, but written by ID" else "named, but written whole" });
                return error.TestUnexpectedResult;
            }
        }
    }
}

test "a prototype's slots name its own track and its 3D reference's own plane when the action is done again" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const ri = try h.do(&m, .addReference3d, .{ "Cap", "cap.step", .z });
    const plane = try h.do(&m, .addReferencePlane, .{ m.references3d.items[ri].id, model.RefPlane{ .name = "Top", .place = .translate(measure.mm(0), measure.mm(0), measure.mm(8)) } });
    const id = try h.do(&m, .addPrototype, .{ "Key", model.PrototypeSpec{ .tracks = &.{.{ .name = "top" }} } });
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var p = try m.proto(id).spec(arena.allocator());
    p.solids = &.{.{
        .reference = space_list.refTo(model.Reference3d, m.references3d.items[ri]),
        .slots = &.{.{ .track = m.protoTrackRef(m.proto(id).tracks.items[0].id), .plane = m.refPlaneRef(plane) }},
    }};
    try h.do(&m, .setPrototype, .{ id, p });
    try h.do(&m, .setReference3d, .{ m.references3d.items[ri].id, m.references3d.items[ri].own() });
    try testing.expect(try h.undo(&m));
    try testing.expect(try h.redoStep(&m));
    var again = try h.replayed(gpa);
    defer again.deinit();
    for ([_]*Model{ &m, &again }) |x| {
        const slot = x.proto(id).solids[0].slots[0];
        try testing.expect(space_list.deref(model.TileTrack, slot.track).? == x.proto(id).tracks.items[0]);
        try testing.expect(space_list.deref(model.RefPlane, slot.plane).? == x.references3d.items[ri].planes.items[0]);
    }
}

test "every op encodes and decodes, as the file's log will hold them" {
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const op: Op = .{ .moveArt = .{ 3, 1, .{ .x = 0.1, .y = -2.5 } } };
    const bytes = try encodeOp(gpa, op);
    defer gpa.free(bytes);
    const back = try decodeOp(arena.allocator(), bytes, null);
    try testing.expectEqual(3, back.moveArt[0]);
    try testing.expectEqual(-2.5, back.moveArt[2].y);
}

// The native file (its log, writing and opening) is in lib/format/native/file.zig;
// its names stay here.
test "undo and redo give each step back as it was, however far, past a fold" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 200);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    var was: std.ArrayList(u64) = .empty;
    defer was.deinit(gpa);
    try was.append(gpa, try modelHash(gpa, &m));
    _ = try h.do(&m, .addArt, .{ c, .{ .name = "A", .at = .{ .x = 1, .y = 2 }, .shapes = &.{} } });
    try was.append(gpa, try modelHash(gpa, &m));
    for (1..150) |i| {
        // Now and then a step of many entries, and one that makes IDs.
        if (i % 40 == 0) {
            for (0..30) |k| try h.doMerged(&m, i, .moveArt, .{ c, 0, .{ .x = @floatFromInt(i), .y = @floatFromInt(k) } });
        } else if (i % 25 == 0) {
            _ = try h.do(&m, .addSketchSpace, .{"S"});
        } else try h.do(&m, .moveArt, .{ c, 0, .{ .x = @floatFromInt(i), .y = 0 } });
        try was.append(gpa, try modelHash(gpa, &m));
    }
    // The oldest folded away, as past the limits.
    const folded = for (h.log.items, 0..) |e, i| {
        if (e.step == 41) break i;
    } else unreachable;
    try h.fold(folded);
    var steps = was.items.len - 1;
    while (try h.undo(&m)) {
        steps -= 1;
        try testing.expectEqual(was.items[steps], try modelHash(gpa, &m));
        // Back and forth on the way.
        if (steps % 7 == 0) {
            try testing.expect(try h.redoStep(&m));
            try testing.expectEqual(was.items[steps + 1], try modelHash(gpa, &m));
            try testing.expect(try h.undo(&m));
            try testing.expectEqual(was.items[steps], try modelHash(gpa, &m));
        }
    }
    try testing.expectEqual(40, steps);
    while (try h.redoStep(&m)) steps += 1;
    try testing.expectEqual(was.items.len - 1, steps);
    try testing.expectEqual(was.items[steps], try modelHash(gpa, &m));
}

const file = native.file;
pub const segment_block = file.segment_block;
pub const trailer_block = file.trailer_block;
pub const Writer = file.Writer;
pub const tool_version = file.tool_version;
pub const writerId = file.writerId;
pub const Segment = file.Segment;
pub const Meta = file.Meta;
pub const readMeta = file.readMeta;
pub const WriteKind = file.WriteKind;
pub const WriteError = file.WriteError;
pub const prepareWrite = file.prepareWrite;
pub const fileBytes = file.fileBytes;
pub const archiveBytes = file.archiveBytes;
pub const entriesKey = native.archive.entriesKey;
pub const Unsaved = file.Unsaved;
pub const Opened = file.Opened;
pub const openFile = file.openFile;

test "a block is one step: its cells, style and merge undone together" {
    var m: Model = .init(testing.allocator);
    defer m.deinit();
    var h: History = .init(testing.allocator);
    defer h.deinit();
    try h.reset(&m);
    const id = try h.do(&m, .addWorksheet, .{ "Costs", @as(usize, 3), @as(usize, 5) });
    const before = h.stepCount();
    var b: model.sheet_block_.Block = .init(testing.allocator);
    defer b.deinit();
    try b.setCell(1, 1, "2");
    try b.setCell(2, 1, "3");
    try b.setCell(3, 1, "=B2*B3");
    try b.setStyle(.{ .col = 1, .cols = 1 }, "fill", "lightyellow");
    try b.setStyle(.cell(3, 1), "weight", "bold");
    try b.setStyle(.sheet, "x-mine.note", "kept, not read");
    try h.do(&m, .applySheetBlock, .{ id, b.edits.items });
    try testing.expectEqual(before + 1, h.stepCount());
    const sh = m.sheets.items[m.sheetIndex(id).?];
    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("6", m.sheetFormulaShown(m.sheetIndex(id).?, 3, 1, &buf).?);
    try testing.expect(sh.style.bold(3, 1));
    try testing.expectEqualStrings("kept, not read", sh.style.get(0, 3, "x-mine.note").?);
    const c = m.sheetCalc().?;
    try testing.expect(c.changed.items.len >= 3);
    _ = try h.undo(&m);
    const back = m.sheets.items[m.sheetIndex(id).?];
    try testing.expectEqualStrings("", back.gridCell(3, 1));
    try testing.expect(back.style.props.items.len == 0);
    // Undone by its inverse edits, not by replaying.
    try testing.expectEqual(@as(u32, 1), h.inverse_undos);
    try testing.expectEqual(@as(u32, 0), h.replayed_undos);
}

test "sheet blocks undone by inverse edits reach each state again, then redo" {
    var m: Model = .init(testing.allocator);
    defer m.deinit();
    var h: History = .init(testing.allocator);
    defer h.deinit();
    try h.reset(&m);
    const id = try h.do(&m, .addWorksheet, .{ "Costs", @as(usize, 3), @as(usize, 4) });
    var hashes: std.ArrayList(u64) = .empty;
    defer hashes.deinit(testing.allocator);
    const blocks = [_][]const model.sheet_block_.Edit{
        &.{ .{ .cell = .{ .row = 1, .col = 1, .text = "2" } }, .{ .cell = .{ .row = 2, .col = 1, .text = "=B2*3" } } },
        &.{.{ .insert_row = .{ .at = 2, .name = "" } }},
        &.{.{ .merge = .{ .row = 1, .col = 1, .rows = 2, .cols = 2 } }},
        &.{.{ .style = .{ .target = .cell(3, 2), .key = "weight", .value = "bold" } }},
        &.{ .{ .remove_column = .{ .col = 2 } }, .{ .cell = .{ .row = 4, .col = 2, .text = "=SUM(B1:B4)" } } },
        &.{.{ .move = .{ .row = 3, .col = 1, .rows = 2, .cols = 1, .to_row = 5, .to_col = 3 } }},
        // Column A is as any other.
        &.{.{ .cell = .{ .row = 2, .col = 0, .text = "Bolt" } }},
        &.{.{ .insert_column = .{ .at = 0, .title = "Kind" } }},
        &.{ .{ .insert_column = .{ .at = 1, .title = "" } }, .{ .cell = .{ .row = 3, .col = 0, .text = "Nut" } }, .{ .remove_row = .{ .row = 1 } } },
        &.{.{ .remove_column = .{ .col = 0 } }},
    };
    for (blocks) |b| {
        try hashes.append(testing.allocator, try modelHash(testing.allocator, &m));
        try h.do(&m, .applySheetBlock, .{ id, b });
    }
    const end = try modelHash(testing.allocator, &m);
    while (hashes.pop()) |want| {
        try testing.expect(try h.undo(&m));
        try testing.expectEqual(want, try modelHash(testing.allocator, &m));
    }
    try testing.expectEqual(@as(u32, blocks.len), h.inverse_undos);
    try testing.expectEqual(@as(u32, 0), h.replayed_undos);
    for (blocks) |_| try testing.expect(try h.redoStep(&m));
    try testing.expectEqual(end, try modelHash(testing.allocator, &m));
}

test "what constraints, groups, projections and formulas hold: the objects themselves, by ID once gone" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    var h: History = .init(gpa);
    defer h.deinit();
    _ = try m.startCanvas(.mm);
    const style = try m.addStyle("Body", .{ .cap_height = 3 });
    var ids: [3]model.ObjectId = undefined;
    for (&ids, 0..) |*id, k| {
        const pi = try m.placePanel("P", .{ .space = m.spaceRef(0), .w = model.measure.mm(20), .h = model.measure.mm(10) }, .{ .x = 30 * @as(f64, @floatFromInt(k)), .y = 0 });
        id.* = m.panels.items[pi].id;
    }
    _ = try m.addTracks(.{ .space = 0 }, .{ .name = "t", .origin = .{ .x = 0, .y = 50 }, .style = style, .count = 1, .length = 10, .pitch = 5 });
    const track = m.regionsIn(.{ .space = 0 })[0].id;
    try h.reset(&m);
    _ = try h.do(&m, .addConstraint, .{.{ .a = .{ .object = .by(ids[1]), .feature = .left }, .b = .{ .object = .by(track), .feature = .right }, .value = 5 }});
    _ = try h.do(&m, .addEqualSet, .{ &ids, false });
    const inner = try h.do(&m, .makeGroup, .{ ids[0..2], "inner" });
    const outer = try h.do(&m, .makeGroup, .{ &.{ inner, track }, "outer" });
    const gen = try h.do(&m, .addGenerated, .{ 0, "made", "none", "none", "", .{ .x = 0, .y = 0 } });
    const si = try h.do(&m, .addSketchSpace, .{"cutter"});
    const proj = try h.do(&m, .addProjection, .{ 0, .{ .sketch = m.refFor(model.SketchItem, m.sketches.items[si].id), .targets = &.{.by(gen)} } });
    try h.do(&m, .setTrackSize, .{ .{ .space = 0 }, 0, "length", "=4*u" });

    const Check = struct {
        fn all(x: *Model, panels: [3]model.ObjectId, tr: model.ObjectId, groups: [2]model.ObjectId, gn: model.ObjectId, pr: model.ObjectId) !void {
            const c = x.constraints.items[0];
            try testing.expectEqual(x.panels.items[1], space_list.deref(model.Face, c.a.object.face).?);
            try testing.expectEqual(x.regionsIn(.{ .space = 0 })[0], space_list.deref(model.TileRegion, c.b.object.track).?);
            for (x.constraints.items[1].peers.items, panels, 0..) |g, id, i| {
                try testing.expectEqual(id, g.id());
                try testing.expectEqual(x.panels.items[i], space_list.deref(model.Face, g.face).?);
            }
            const o = x.group(groups[1]).?;
            try testing.expectEqual(x.group(groups[0]).?, space_list.deref(model.Group, o.members.items[0].group).?);
            try testing.expectEqual(tr, o.members.items[1].id());
            try testing.expect(o.members.items[1] == .track);
            const t = x.projectionPtr(pr).?.targets;
            try testing.expectEqual(x.generatedPtr(gn).?, space_list.deref(model.Generated, t[0].generated).?);
            for (x.bindings.items) |b| if (b.target == .field) try testing.expect(b.target.field.object == .track);
        }
    };
    try Check.all(&m, ids, track, .{ inner, outer }, gen, proj);
    // Saved and read, and made again from the log: the objects of the
    // document they are in.
    const bytes = try native.encode(gpa, &m);
    defer gpa.free(bytes);
    var back = try native.decode(gpa, bytes);
    defer back.deinit();
    try Check.all(&back, ids, track, .{ inner, outer }, gen, proj);
    try testing.expect(try h.undo(&m));
    try testing.expect(try h.undo(&m));
    try testing.expect(try h.redoStep(&m));
    try testing.expect(try h.redoStep(&m));
    try Check.all(&m, ids, track, .{ inner, outer }, gen, proj);
    // A projection given back as it is, changed: it holds the object, no
    // copy of it, when done again.
    var p = m.projectionPtr(proj).?.*;
    p.raise = true;
    try h.do(&m, .setProjection, .{ proj, p });
    try testing.expect(try h.undo(&m));
    try testing.expect(try h.redoStep(&m));
    try Check.all(&m, ids, track, .{ inner, outer }, gen, proj);

    // A panel gone: its constraint names it still, by ID, and says it has
    // lost it; the set keeps the rest; undone, it is the panel again.
    try h.do(&m, .removePanel, .{1});
    try testing.expectEqual(ids[1], m.constraints.items[0].a.object.by_id);
    try testing.expect(constrain.abandoned(&m, m.constraints.items[0].*));
    try testing.expect(!constrain.abandoned(&m, m.constraints.items[1].*));
    try testing.expectEqual(@as(usize, 1), m.group(inner).?.members.items.len);
    const without = try native.encode(gpa, &m);
    defer gpa.free(without);
    var lost = try native.decode(gpa, without);
    defer lost.deinit();
    try testing.expectEqual(ids[1], lost.constraints.items[0].a.object.by_id);
    try testing.expectEqual(@as(usize, 2), lost.panels.items.len);
    try testing.expect(try h.undo(&m));
    try Check.all(&m, ids, track, .{ inner, outer }, gen, proj);
}
