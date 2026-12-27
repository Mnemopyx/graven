//! Guides (plan 11, the owner, 2026-12-06): a tutorial carried through one
//! project, chapter by chapter, in a docked Guide pane. Each step says what
//! to do; where Graven can see it done in the document, a named check
//! ticks it (progress is derived, never saved); where it cannot, the step
//! has a box the user ticks, and only those ticks are saved, in the
//! project file. A step may name an interface element (elements.zig) that
//! "Show me" pulses where it is drawn, and its text may hold
//! `{action:name}`, shown as that action's key from the keymap.
//!
//! Each chapter makes a part of its own in the project from a starter: the
//! chapter's piece part-made, the steps its chapter teaches left to do. A
//! chapter may be started on its own (jump in), whatever came before.
//!
//! Guided motions (plan 13, the owner, 2026-12-07): a step may hold
//! beats, each one motion of it: a key to press (lit, with a callout), an
//! object to pick (outlined), a gesture to draw on the canvas (start and
//! end zones, hints only: any drag that makes the thing counts), a track
//! to fill (its content ghosted; Tab accepts the ghost; any content that
//! fits counts). Beats tick from what the user does, in order; one done
//! ahead ticks those before it.
//!
//! Only data here; what each check reads and how a chapter is opened is in
//! main.zig (`guideCheck`, `startGuideChapter`).

/// What the document must hold for a step to be done.
pub const Check = union(enum) {
    /// Nothing to see: the user ticks it.
    none,
    /// A panel has fold lines.
    folds,
    /// A plan's print operation tiles a panel across sheets.
    tiles_a_panel,
    /// A prototype has a back face.
    back_face,
    /// A plan's print operation lays a build sheet's pieces out on sheets.
    lays_out_pieces,
    /// The build sheet whose name begins so has at least this many rows.
    sheet_rows: struct { sheet: []const u8, at_least: usize },
    /// A plan lays pieces out on a 3D printer's bed.
    bed,
    /// A plan prints an article as a booklet.
    booklet,
    /// An article runs to at least this many pages.
    pages: usize,
    /// The panel so named has an open track (not its ring) holding content
    /// that fits: nothing runs over.
    filled_track: []const u8,
};

/// A point on a panel: mm from its frame's origin (bottom-left, y up).
pub const At = [2]f64;

/// One motion of a step.
pub const Beat = struct {
    /// The callout's words beside its target; `{action:name}` is that
    /// action's key.
    say: []const u8,
    what: union(enum) {
        /// An element to press (its registry id; when an action, done when
        /// it runs, by any way in). `alts`: lit instead when it is not
        /// shown (another variant of the same key), and count too.
        press: struct { element: []const u8, alts: []const []const u8 = &.{} },
        /// The panel so named to choose.
        pick: []const u8,
        /// A gesture on the panel so named, from one point to another (hints:
        /// done when the panel has an open track, wherever it was drawn).
        draw: struct { panel: []const u8, from: At, to: At },
        /// The panel's newest open track to fill: `ghost` shown faint while
        /// it is empty (Tab accepts it). Done as `filled_track`.
        fill: struct { panel: []const u8, ghost: []const u8 },
    },
};

pub const Step = struct {
    text: []const u8,
    check: Check = .none,
    /// The element "Show me" points at (`*` for any one number).
    element: ?[]const u8 = null,
    /// Said when it is not on screen: where to find it.
    where: []const u8 = "",
    /// Its motions, in order (plan 13).
    beats: []const Beat = &.{},
};

pub const Chapter = struct {
    /// Its key: the part's file stem, and the saved ticks' prefix.
    key: []const u8,
    title: []const u8,
    /// One line on what it makes.
    line: []const u8,
    /// What its part starts as: the example file opened, as an untitled copy.
    example: []const u8,
    steps: []const Step,
};

pub const Guide = struct {
    key: []const u8,
    title: []const u8,
    /// The project a new start makes.
    project: []const u8,
    chapters: []const Chapter,
};

pub const board_game = Guide{
    .key = "board-game",
    .title = "Make a board game",
    .project = "Starward Estates",
    .chapters = &.{
        .{
            .key = "board",
            .title = "The board",
            .line = "A square board of 32 spaces round a closed track, folded in four and printed in tiles",
            .example = "examples/starters/board.gnf",
            .steps = &.{
                .{ .text = "The board's spaces come from its build sheet, open beside: each row makes one space round the track. Change a space's title there and watch its lot follow." },
                .{ .text = "Lot rows name a deed's row in the project's Deeds part: their title, price and colour are read through from it. Open the deeds part, change a deed's band colour in its Deed sheet, and the board's lots change too." },
                .{
                    .text = "Put the game's name across the middle of the board: choose the board, choose Track ({action:tool.layout-single-track}), drag a line across it, then type the name.",
                    .check = .{ .filled_track = "Board" },
                    .beats = &.{
                        .{ .say = "Click inside the board to choose it", .what = .{ .pick = "Board" } },
                        .{ .say = "Choose Track: {action:tool.layout-single-track}", .what = .{ .press = .{ .element = "tool.layout-single-track", .alts = &.{ "tool.layout-column-of-rows", "tool.layout-row-of-columns", "tool.layout-single-column" } } } },
                        .{ .say = "Drag from 1 to 2 across the board", .what = .{ .draw = .{ .panel = "Board", .from = .{ 80, 250 }, .to = .{ 420, 250 } } } },
                        .{ .say = "Type the game's name (Tab: this one)", .what = .{ .fill = .{ .panel = "Board", .ghost = "STARWARD ESTATES" } } },
                    },
                },
                .{
                    .text = "Fold the board in four: choose the board panel, then pick a fold layout under Folds in Properties.",
                    .check = .folds,
                    .element = "panel.folds",
                    .where = "Click inside the board to choose its panel; Folds is in Properties.",
                    .beats = &.{
                        .{ .say = "Click inside the board to choose it", .what = .{ .pick = "Board" } },
                        .{ .say = "Pick a fold layout", .what = .{ .press = .{ .element = "panel.folds" } } },
                    },
                },
                .{ .text = "Add a plan that prints the board: Add a plan, add a print operation, then tick the board under its panels. It is tiled across sheets, with overlaps to glue.", .check = .tiles_a_panel, .element = "plans.add-a-plan", .where = "Plans are in the Browser, under Manufacturing: choose Plans to add one." },
                .{ .text = "Open the plan in a manufacturing view to see the tiles, their labels and the leaves of the folded board.", .element = "plan.open-in-a-manufacturing-view", .where = "Choose the plan in the Browser; the button is in Properties." },
            },
        },
        .{
            .key = "money",
            .title = "The money",
            .line = "Credit notes in seven values, each its own colour, made from one build sheet",
            .example = "examples/starters/money.gnf",
            .steps = &.{
                .{ .text = "Every note is one row of the Note sheet. Change a value's colour in its tint column: the note's band and value follow." },
                .{ .text = "Make more of a value: its Quantity says how many copies are made. Add a row for a 1000 credit note.", .check = .{ .sheet_rows = .{ .sheet = "Note", .at_least = 8 } }, .element = "sheet.cell.insert-rows", .where = "Click a row of the Note sheet, open beside the canvas: Insert rows is on the ribbon (Ctrl++)." },
                .{ .text = "Give the notes a back: choose the Note prototype (Browser, Prototypes) and Add a back face.", .check = .back_face, .element = "prototype.add-a-back-face", .where = "Choose the Note prototype in the Browser; the button is in Properties." },
                .{ .text = "Add a plan that prints the notes on Letter or A4, laid out for a trimmer, their backs on the reverse.", .check = .lays_out_pieces, .element = "plans.add-a-plan", .where = "Plans are in the Browser, under Manufacturing." },
            },
        },
        .{
            .key = "cards",
            .title = "The cards",
            .line = "The Transmission deck: a card per row, its picture from the art column",
            .example = "examples/starters/cards.gnf",
            .steps = &.{
                .{ .text = "Each card is a row of the Card sheet: its title, what it does, how many, and its picture by name." },
                .{ .text = "\u{201c}Asteroid claim\u{201d} names a picture, Nebula, the project lacks: it is flagged. Name one it has, such as Forest." },
                .{ .text = "Add a card of your own: a new row makes it.", .check = .{ .sheet_rows = .{ .sheet = "Card", .at_least = 8 } }, .element = "sheet.cell.insert-rows", .where = "Click a row of the Card sheet, open beside the canvas: Insert rows is on the ribbon (Ctrl++)." },
                .{ .text = "Give the cards a back: choose the Card prototype and Add a back face. Put the deck's name on it.", .check = .back_face, .element = "prototype.add-a-back-face", .where = "Choose the Card prototype in the Browser; the button is in Properties." },
            },
        },
        .{
            .key = "deeds",
            .title = "The title deeds",
            .line = "22 deeds, a band in each colour group's colour, a rent table on every one",
            .example = "examples/starters/deeds.gnf",
            .steps = &.{
                .{ .text = "The band column sets each deed's colour slot: the band across its top and its rent's colour." },
                .{ .text = "The rent table on each deed reads its values from the deed's row: change a rent in the sheet." },
                .{ .text = "Stations are another prototype, picked per row by the design column. Change a station's design to Deed and back." },
                .{ .text = "Add a plan that prints the deeds, nine to a sheet, their backs on the long edge.", .check = .lays_out_pieces, .element = "plans.add-a-plan", .where = "Plans are in the Browser, under Manufacturing." },
            },
        },
        .{
            .key = "pieces",
            .title = "The playing pieces",
            .line = "Rockets, domes and towers, 3D printed, laid out on the printer's bed by Graven",
            .example = "examples/starters/pieces.gnf",
            .steps = &.{
                .{ .text = "The rocket is a 3D reference (an STL file): Graven reads it, never edits it. Domes and towers are flat pieces given a height." },
                .{ .text = "Each piece's build sheet says how many and in what colour." },
                .{ .text = "Add a plan with a 3D print operation and lay the pieces out on its bed: Graven fills plates, a colour at a time.", .check = .bed, .element = "plans.add-a-plan", .where = "Plans are in the Browser, under Manufacturing." },
                .{ .text = "Write the plan's files: one 3MF a plate, ready for the slicer.", .element = "plan.write-files-for-this-plan", .where = "Choose the plan; the button is at the foot of Properties." },
            },
        },
        .{
            .key = "rulebook",
            .title = "The rulebook",
            .line = "The rules set on pages from a page layout, printed and folded as a booklet",
            .example = "examples/starters/rulebook.gnf",
            .steps = &.{
                .{ .text = "The rules are one flow, set page after page from the article's page layout: its running head and folio are fields, {page} and {article}." },
                .{ .text = "Add a rule of your own at the end: when the text runs over, a page is added.", .check = .{ .pages = 3 } },
                .{ .text = "Add a plan that prints the rulebook as a booklet: a print operation, then the article under Booklet.", .check = .booklet, .element = "plans.add-a-plan", .where = "Plans are in the Browser, under Manufacturing." },
                .{ .text = "Open the plan in a manufacturing view: each sheet's pages in saddle-stitch order, fold and trim marks on them.", .element = "plan.open-in-a-manufacturing-view", .where = "Choose the plan in the Browser; the button is in Properties." },
            },
        },
    },
};

pub const all = [_]*const Guide{&board_game};

pub fn byKey(key: []const u8) ?*const Guide {
    for (all) |g| if (eql(g.key, key)) return g;
    return null;
}

/// The saved tick's key: "<chapter>.<step, from 1>".
pub fn tickKey(buf: []u8, chapter: []const u8, step: usize) []const u8 {
    return @import("std").fmt.bufPrint(buf, "{s}.{d}", .{ chapter, step + 1 }) catch "";
}

fn eql(x: []const u8, y: []const u8) bool {
    return @import("std").mem.eql(u8, x, y);
}

test "every chapter has steps, keys unique" {
    const std = @import("std");
    for (all) |g| for (g.chapters, 0..) |c, i| {
        try std.testing.expect(c.steps.len > 0 and c.steps.len <= 8);
        for (g.chapters[i + 1 ..]) |d| try std.testing.expect(!eql(c.key, d.key));
    };
}
