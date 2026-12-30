//! Use cases: guided starters (the owner, 2026-12-05: "it's not obvious how
//! to start ... presenting a few use cases that are fairly specific"). Each
//! is a thing a person might want to make; choosing one opens a starter for
//! it (a part already set up for that job) with its next steps in a small
//! card over the view, so the first thing learnt is how to finish a real
//! piece of work.
//!
//! Only data here: titles, lines, steps and which example file is
//! the starter. Each is opened by `openUseCase` in main.zig.

pub const UseCase = struct {
    /// What it makes, short: the card's title.
    title: []const u8,
    /// One line on what you make.
    line: []const u8,
    /// What it is made with (machines, services).
    made: []const u8,
    /// The next steps, in order, shown in the card over the view.
    steps: []const []const u8,
    /// Its starter: the example file it opens, as an untitled copy. Null:
    /// the board-game guide (plan 11), whose chapters have their own.
    example: ?[]const u8,
};

pub const all = [_]UseCase{
    .{
        .title = "Synth module front panel",
        .line = "A 6 HP Eurorack panel: holes for jacks, a pot, a switch and an LED, with labels",
        .made = "Laser or blade cutter, card or acrylic",
        .example = "examples/eurorack.gnf",
        .steps = &.{
            "Click into a label, such as RATE, and type your own.",
            "Double-click \u{201c}Eddy panel\u{201d} in the Browser to open its sketch: C draws a circle, F makes a closed shape a hole.",
            "U puts the sketch's changes on the panel; Esc leaves the sketch.",
            "C on the canvas checks the panel against its plan.",
            "File \u{203a} Export SVG writes the file to cut.",
        },
    },
    .{
        .title = "Board game tiles",
        .line = "A sheet of hexagonal tiles, each printed with your art to its edges",
        .made = "Printed, then laser cut with tabs",
        .example = "examples/hex-tiles.gnf",
        .steps = &.{
            "Click a tile: Properties shows its image fill.",
            "Place your own art (File \u{203a} Place reference image), then fill tiles with it.",
            "C checks the sheet against its plan: bleed, web and cuts.",
            "File \u{203a} Export SVG writes the print and the cut.",
        },
    },
    .{
        .title = "Keypad or calculator legends",
        .line = "Legends set exactly on a grid of keys, the keys and their plate",
        .made = "Multi-colour 3D print (3MF), or printed labels",
        .example = "examples/hp15c.gnf",
        .steps = &.{
            "Click a key's legend and type: maths works too (Ctrl+\\ for an equation).",
            "Y opens the styles: change the font or size of every legend at once.",
            "The legend sheet (Browser, Sheets) holds every legend as a table.",
            "C checks the keys against their plan; File \u{203a} Export panel as 3MF prints them.",
        },
    },
    .{
        .title = "Dial or gauge face",
        .line = "A knob scale or a clock face, its ticks and labels round it",
        .made = "Laser engraved, printed, or as a decal",
        .example = "examples/starters/dial.gnf",
        .steps = &.{
            "Click the gauge: Properties sets its sweep, ticks and labels.",
            "Its labels come from a sheet: edit them there and the dial follows.",
            "Drag a dial's centre to move it; L locks a point where it is.",
            "Esc leaves the sketch; P on the canvas makes a drawing a panel to make.",
        },
    },
    .{
        .title = "Engraved nameplate",
        .line = "A name on a plate with a border and two screw holes",
        .made = "Laser cut and engraved, or CNC",
        .example = "examples/starters/nameplate.gnf",
        .steps = &.{
            "Click into the name and type your own.",
            "Y opens the styles: pick a font and size for the name.",
            "T draws another line of text where you drag.",
            "File \u{203a} Export SVG writes the file to cut and engrave.",
        },
    },
    .{
        .title = "Make a board game",
        .line = "A guided project: the board, money, cards, deeds, pieces and rulebook of a game of your own",
        .made = "Printed, cut, folded and 3D printed",
        .example = null,
        // Its steps are the Guide pane's, chapter by chapter.
        .steps = &.{},
    },
};
