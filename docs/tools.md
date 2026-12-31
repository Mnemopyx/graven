# Tools: the kit

Mnemopyx, 2026-12-23: build toolkits that keep development on consistent, maintainable paths, not one-offs. `lib/tools` (`graven_tools`) is the first: what tools are made with. The design and its reasons: https://claude.ai/artifact/M7WpM8r9Cr8QcKWmTra5bp.

## A new tool

1. A file in `lib/tools`: its questions, and a function that makes something of the answers. Copy `tangent_arc.zig`.
2. A line in `all` in `lib/tools/root.zig`.
3. Its name in `SkTool`, its button in `elements.zig`, its icon. Nothing else about it is written in the GUI.
4. `zig build tools-test`: the rules below, over every tool in `all`, from its `example`.

A tool that works on the canvas's document is made the same way in `lib/tools/canvas` (copy `shape.zig`; its line in `all` in `canvas/root.zig`; its name in `app.Tool`). It writes with the document's own actions, `m.do(.addShape, …)`.

What a press on a sheet's grid takes hold of is a tool in `lib/tools/sheet` (copy `move.zig`; its line in `all` in `sheet/root.zig`). It makes a block of edits to the sheet, and says what is shown until then.

A `SkTool` or an `app.Tool` that is not in its `all` does not compile (`others` in `apps/gui/sketch/run.zig`: text and the "Offset as you draw" switch, which are no tools of the kit's). When something does not fit, the kit is extended, not passed by.

## The model

A tool is a list of questions, each a function of the answers so far, and `make(answers)`, which gives sub-actions (`SketchEdit`s) or a refusal. Its whole state is the answers given (`Run`).

| State | Events that leave it |
|---|---|
| no tool | `choose` |
| asking | `answer` (the last one: making), `escape`, `choose` |
| making | the result (given to the document, or refused: the last question asked again), `escape` |

**Two ways to draw, for every tool** (Mnemopyx, 2026-12-30: "Click, drag, release. Click, move, click."). A press answers what is asked, and its release, the pointer having moved, answers what is asked next, at any step; let go where it was pressed, it is a click. So a three-click arc is a drag and a click, and a polyline goes on by either. The kit does this (`Session.release`); a tool says nothing about it, except what a click alone means (`click`: one answer, or the next too). A press that ends a run begins nothing by being let go. Escape while the button is held: letting go then answers nothing. Only a held tool (`held`: a press on something there) is different, being one drag by nature.

Events are named, never keys or buttons. Answers are synchronous: each is of the question asked. Escape is asynchronous: it is taken in any state, and only the kit handles it. How far it goes is one setting for every tool (`Escape`: `back`, `cancel`, `deselect`; Settings, General, "Escape in a tool"). Something held (a drag) has one level.

| Piece | What it does |
|---|---|
| `kit.zig` | the machine's parts, for any world: a world says what an answer lands on, what `make` is given, and how a run is made and given over |
| `Session` | the machine: events in, previews and results out |
| `Maker` | what `make` is given: `do` a sub-action, `draw` what the tool is for, `join` a point to what an answer landed on, `refuse` |
| `copies.zig` | "As you draw": sub-actions added after any tool's own |
| `guides.zig` | drawing inside a symmetry guide: which guide takes a run, and whether the shape is about its centre |
| `job.zig` | `make` run on a lane (`lib/jobs`) in a copy of the sketch |
| `Model.editSketchRun` | the document takes the whole run as one action, and does not solve it again |
| `canvas/job.zig` | `make` run on a lane in a copy of the document; `History.adopt` takes its actions in as one step |
| `here.zig` | a lane without a thread: `make` run as it is asked for, for a world with next to nothing to work out |
| `apps/gui/sketch/run.zig`, `apps/gui/canvas/run.zig`, `apps/gui/sheet/run.zig`, `apps/gui/tabs.zig` | the pointer and clicks turned into events; previews drawn; results handed over |

What a tool can ask of the kit, beyond a list of questions:

| Field | For |
|---|---|
| `next(given, options)` | questions that depend on the answers (a fillet by its corner, or by two edges) or on what is set |
| `check` | why an answer will not do, or what it is taken to mean; quick, on the event thread |
| `gather` | a tool that works on what is chosen: whether a click answers, or chooses more (mirror, radial) |
| `holds` | whether what an answer is on can hold what is offered there (a dragged point: not its own line) |
| `early` | something to show before the first answer (offset lights what it takes) |
| `Question.offers` | constraints suggested by an answer, made only when accepted (below) |
| `Tool.centred` | a shape about its first answer: that answer and the rest as a symmetry guide's centre has them (a rectangle made square), or why it can't be. Without it, the shape is always copied |
| `Question.fine`, `Tool.fine` | its answer is given closer up than the sketch is seen: where, and how wide if known. Magnify (`/`, a button in the tool's options) is then offered, never done unasked (`apps/gui/canvas/magnify.zig`) |
| `Question.size` | what its answer sizes (`last`: how far from the answer before; `box`; `made`: `Maker.size`, from `Answer.typed`): a digit types it at once, Tab the next, + and - step it, Shift+Enter keeps what was typed as a dimension (`sizes.zig`, nothing for the tool to do); `radius`: it is called r |
| `Tool.count` | how many of something it makes: [ and ]; `tools.counts` for an option with ends |
| `Question.turns`, `Maker.way` | which way a distance lies counts too: its angle is shown and typed with it, and Alt leaves it unsnapped (`Answer.free`) |
| `Maker.guide` | a dashed line the preview shows, for a distance being pulled |
| `Options` | what is set on the ribbon and in Properties: sides, counts, tiles |
| `Maker.next`, `choose`, `size`, `lit`, `gone`, `gained` | the next run's first answer (polyline); what is chosen after; the readout's value; what the preview marks |

## What is offered of an answer

A constraint an answer suggests is shown by the pointer and made only when it is accepted (Mnemopyx, 2026-12-04 and 24: offered, not applied silently). A tool says what each of its questions can take, and nothing more:

    .{ .kind = .place, .ask = "Click where the line ends. ", .offers = .{ .on = .held, .lie = .any, .like = .length } },

| `Offers` | What `make` calls | Offered as |
|---|---|---|
| `on = .held` | `m.join` | joined (C), on a point or a crossing; on the curve (O) |
| `on = .passes` | `m.through` | on it (O): what is drawn passes through a point |
| `lie = .turned` | `m.lie` | level (H) or upright (V); parallel (P) or square (N) to a line |
| `lie = .any` | `m.lie` | those, and tangent (T) to a circle or an arc |
| `like` | `m.like` | equal (E): a line's length, a circle's radius |
| `meets` | `m.joinAll` | joined (C), every place where what is made meets what was there or itself: Paste, Mirror, Radial |

`make` calls these whether or not anything was accepted: they do nothing unless the answer says so (`Answer.kept`). Accepting a point or a crossing leaves nothing of the place open, so it is the answer at once, with no click after (`tools.settles`, `sketch_run.accept`; Mnemopyx, 2026-12-25: a circle's centre accepted and moved away from was lost); accepted on a curve, the place keeps to the curve wherever the pointer goes, and a click says where along it. Something dragged is still let go by hand. The kit keeps what is accepted of the answer being placed (`Session.taken`): with what it is on, until it is on something else; a way to lie and a size, wherever the pointer goes, until the place is given. How a line nearly lies is worked out in `relate.zig` (`hints`), of the curves where it starts and the one the pointer touched last, and `relate.place` puts the answer where the relation accepted has it. What a question asks for by its kind (a curve's end) is not offered but held. The GUI draws the marks (`sigils.drawOffers`) and gives the constraint keys and ribbon buttons to the offer first (`skConstrain`); its settings (`sketch_place.SkAuto`: off, offered, applied) decide what is offered at all. A test over every tool checks that what a question offers is what accepting makes.

## Inside a symmetry guide

A tool knows nothing of guides but `Tool.centred` (Mnemopyx, 2026-12-29; `guides.zig`, `skl.guide`). The first answer decides: inside a guide that is on, or on something drawn in one, the run is that guide's. What it draws is given to the guide after `make`, by the same step that "As you draw" uses (`copies.after`, `SketchEdit.as_drawn`): copied into the other sections, a copy that would land on something there left out. Begun on the guide's centre by a tool with `centred`, it is held to the symmetry instead, and refused in words when it can't repeat. A test runs every tool both ways.

## Rules every tool keeps

1. What is shown last is what is made: the same function makes both.
2. Nothing is written before the last answer.
3. It can be let go at any point, and leaves no trace.
4. One run is one undo step.
5. A refusal changes nothing, says why, and asks again.
6. All of it is made, or none.

## What it says, and where

A tool draws nothing of its own to be read. Its `ask` is shown in the HUD (`apps/gui/hud.zig`) with its name, its variants and its `count`; the value its `size` asks for, and what it `offers`, stand by the pointer, being of that place. (Mnemopyx, 2026-12-29.) An `ask` is a sentence or two that starts with what to do, without the tool's name.

## A tool in an extension

Since 2026-12-29 (Mnemopyx: "I think of the extension installing a tool state machine into Graven"; "we define some standard interactions for our state machine that return the data needed to inform geometry"). Graven runs the tool, in this same kit; the extension says what it asks and makes what was asked for. `extensions/hole-tool` is the example to copy: Graven's own Hole tool, made so (a GUI test holds the two alike).

- **What it asks** is in its `schema.json`, not in code: an operation, as extensions already declare them, some of whose inputs say how they are answered on the canvas (`"x-graven-ask": "place"`). The same description serves the canvas, a form and an MCP client. Only `place` so far, whose answer says what panel is there and what circle the pointer is in (its centre and diameter, however it was made: `lib/layout/circles.zig`); a new way of asking is a line in `asks` (`apps/gui/ext_tools.zig`).
- **What it is set to**: its other inputs, shown in the HUD and given to it with the answers. One with `"x-graven-step": "size"` is stepped by + and -. A tool may offer other settings from what is under the pointer (`suggest`): the HUD says why, S or its button takes them, and nothing is set unasked. `extensions/fastener-holes` is the example.
- **Tables**: it may read a CSV of its own or of an extension it requires (`table`), the document's own sheet of it first, and bring that sheet into the document (`sheet`), so that what it makes can be linked to a cell.
- **What it makes**: the module exports `op_input` and `op_run` (as any operation), called for previews and for the result alike, on a lane, in a copy of the document, with the answers as JSON. It calls the document's actions by name (as `graven_app` does) and may ask a few things of it (`extapi.queries`); it leaves ordinary objects, one undo step. All of module `graven_tool` is described at the top of `ext_tools.zig`.
- **It cannot hold Graven up**: told to stop, or after 5 seconds, it is ended wherever it is. Each call starts afresh; what it wants back at its next use it gives to `remember`.
- `extension.toml`: `kind = "tool"`, `[api] graven_tool = "1.0"`. It may import nothing else.
- Its button joins the ribbon beside the Extensions key. Not yet: a key of its own (the keymap is fixed when Graven is built), and tools in a sketch.

## While it works

- A preview still running when the pointer moves goes on, and the next is of where the pointer is then: frames are skipped, never queued. Each starts from the sketch as it was, so skipping does not change the result.
- Clicks and releases are never skipped. Those made while a result is worked out are the next run's, in order.
- The document changed meanwhile: made again, from the sketch as it is then.
- Undo while something is held or being made drops that, and undoes nothing else.

## What is on it

Every sketch tool, copies as you draw, and all that a press in a sketch takes hold of: geometry, a dimension's value or a sigil (`drag.zig`), a box round what is to be chosen (`box.zig`). Since 2026-12-23. A tool that changes only what is chosen says so (`only_chooses`, `Maker.chooses`) and makes no undo step. Text stays apart: it puts a track in the sketch's space, not geometry in the sketch. The old way (`sketch/make.zig`) is gone.

Panning (Ctrl+drag) is of the view, not the sketch, and stays outside. How marks are measured and placed is `lib/layout/sketch_marks.zig`, shared by the tools and what draws them.

Every tool of the canvas (`lib/tools/canvas`), since 2026-12-23: shapes, arrays, tracks, figures, construction lines, constraints, joining tracks, Transform, Select area; and all that a press there takes hold of: what is chosen, an edge or a corner, a panel, a model, a dimension, a point of a track's path. The sketch's Transform came with them.

- What a canvas tool made is shown in place of the document, laid out as it will be, and the document is put back when it is let go of. One drag is one action in the history (before, one for every move of the pointer).
- Everything drawn on the canvas is dragged out or given by two clicks, as every tool is (above).
- The document is written out once a revision on the event thread (1.2 to 3.5 ms for the three examples, ReleaseFast) and read on the lane (1.2 to 6.6 ms).

**Tools of a 3D view** (2026-12-26): a question of kind `.face` is answered by a click on a face there: `Answer.on.face`, what the face is of and the plane touching it. Reference plane (`plane.zig`) and Project plane onto surface (`project.zig`) are the first. `apps/gui/view3d/face_tool.zig` finds the face under the pointer and gives the answer, for every such tool; what is drawn before the click is the plane or the sketch there, not a trial of the document, as that would build the 3D view again for every move. A click answers; a drag turns the view.

**A sheet's grid** (`lib/tools/sheet`, 2026-12-26): cells chosen by a drag, or pointed at while a formula is typed; the fill handle; the block moved by its edge; a column or row sized. The sheet is not changed, nor copied, before the press is let go: what is under way is an outline or a width drawn over it, in every view of it, and then one block of edits, one undo step (before, a column being sized changed the document on every move of the pointer). Escape and undo let go of what is held.

**Pasting on a canvas** (`canvas/paste.zig`, 2026-12-31): one place asked for, made there from the start (`Tool.pastes`); what is placed is `Conditions.chosen`, the clipboard's (`apps/gui/clipboard.zig`), not the selection.

**Panel editing** (`canvas/stamp.zig`, 2026-12-26): a tile put at a point of a panel's grid, or across the points of a drag, is one canvas tool, in use as long as the mode is; the tile is shown laid out as it will be.

**The views' tabs** (`lib/tools/views`, 2026-12-26): a tab dragged along its window, to another window's tabs, or to one half of a window. What `make` says is done (`Maker.do`) is tried on a copy of the layout (`lib/ui/views.zig`, small), so a place that would change nothing is not shown and not taken. It is no undo step: the layout is of where one looks, not of the document. Escape and undo let go of a tab being dragged. Choosing a tab needs no tool, having nothing to try: a click, a key, a menu and another file all ask `tabs.choose` (`apps/gui/tabs.zig`), the one place a tab is chosen or moved, done once the views are drawn.

**Text typed in a field** (`lib/tools/text`, 2026-12-26; Mnemopyx: "Text field entry has different rules than document editing. Doc editing makes live changes and text field entry is transactional."). The keyboard entering a field chooses the tool; what is typed is a trial, read each time as it would be if accepted; Enter, or leaving the field (Tab, a press elsewhere, its own Set button), is the answer; Escape goes back to what the field held. `apps/gui/fields.zig` is the window's side. A field gives `fields.take` its text entry, the value it shows and a function that reads text (`Reading`: a value, the same, or why not), and makes one action of the value it gets back. Text that would be refused is underlined as it is typed; refused, the status line says why and the field goes back.

| Text | Accepted by |
|---|---|
| Properties, Settings, a dimension's value, a sketch's parameters | Enter, or leaving the field |
| A sheet's cell (the tool `enter`, below) | Enter, another cell, or leaving the sheet for another view or sheet |
| Values typed for a chosen element of a sketch (`sketch/place.zig`) | Enter, or a press in the sketch |
| Values typed while a tool draws | they are part of the tool's own answer |
| A flow, a table's cell, an equation, the expression line | document text (the tool `write`, below): each edit is made as it is typed |
| Prompts | the prompt's button; searches and filters change nothing |

**A sheet's cell typed in** (`lib/tools/sheet/enter.zig`, 2026-12-27): the text is a trial until Enter, another cell or leaving the sheet; what it would be (`Draft`) is worked out as it is typed, cells pointed at and names completed in it. `apps/gui/sheet/entry.zig` owns the one entry there is, whether typed in the cell or in the formula bar.

**Text written in the document** (`lib/tools/writing`, 2026-12-27; Mnemopyx: "Being within a live cursor/caret context would seem quite similar to being within a tool that remains selected after each action."). One tool, `write`: its first answer is where the caret is put, each answer after it one thing done there (`Act`: typed, moved, erased, pasted, made bold, a row added). What is done is the document's at once, as actions of the history, and the tool goes on from the caret as that left it. The caret is in a track's flow (`flow.zig`), a table's cell (`cell.zig`) or an expression edited as its source (`expression.zig`), and is the tool's standing answer: `apps/gui/writing.zig` holds it, privately, so nothing else can set it. Others read it (`writing.flow`, `cell`, `expression`, `selection`), put it (`put`, `enterCell`, `enterExpression`), take it away (`leave`) or do something at it (`act`). One act is one undo step; typing since the caret last moved is one together. A new thing to do in text is an `Act`, and what it does in each kind of text.

Not on it: panning, zooming and a sheet's scroll bars, which are of the view; selecting text; the loupe.
