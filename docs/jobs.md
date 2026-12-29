# Work off the event thread

Mnemopyx, 2026-12-23:

- The event system stays responsive: it shares no thread with operations that block for more than about one monitor refresh.
- Long work, usually a loop, that checks for cancellation is fine. Long work that can only be left to drain is a problem, and is indicated as one.
- A slow solver skips frames rather than show every one in between.

`lib/jobs` (`graven_jobs`, imports nothing) is how. Its `root.zig` says how a job is written; `apps/gui/placing.zig` (the canvas laid out) is the example to copy, with `apps/gui/laying.zig`, the event thread's side of it, and `apps/gui/off_thread.zig` holds the GUI's host.

## The pieces

| Piece | What it does |
|---|---|
| `Lane(Work)` | a thread doing one kind of job. `post`, `take` and `cancel` are for the event thread and never wait for the work. `takeWithin(ns)` stays a part of a frame for work that is most often that short, so that it shows in the frame that asked for it |
| `Work.order` | `.newest`: a job posted replaces one waiting, and does not stop the one running. `.all`: each is done, in order. `.newest_first`: each is done, the last posted first (glyphs) |
| `Work.threads` | how many jobs the lane does at a time; one, unless it says (glyph fields: 4) |
| `Task` | what a job checks with: `check()` on each pass of a loop, `at("…")` to say what it is at, `hook` for a library's own stop (zparades' `Stop`: `Sketch.stop`, `solve.Problem.stop`). Waiting is no drain: `pause(ns)` waits for a time, ending at once when told to stop; `outside("…")` and `back()` go round a wait for something outside the program |
| `Host` | what all lanes share. It times the gaps between checks; one longer than a frame (ten in a Debug build) is a `Drain`, told once by name: on standard error, and in the Log pane in developer mode |

## Rules

1. Anything that may take longer than a frame is a job on a lane. Nothing else starts a thread: `lib/jobs/threads_test.zig` searches the sources (`zig build jobs-test`, and in `zig build test`).
2. A job works from its own copies. It touches no global the event thread changes. A whole document is copied with `native.Copy`: `take` on the event thread, `open` in the job; `again` where several jobs start from the same one (see "Copying the document").
3. A result nobody wants any more is dropped by the lane. `cancel` when the document or the question changes.
4. `deinit` is the one call that waits, at the end of the program.
5. Another program (a slicer) is run with `t.program(…)`: it gives what the program said, and ends it when the job is told to stop.
6. What cannot check for itself (a Wasm module's code) runs between `t.endedBy(ctx, f, longest)` and `t.endedByNone()`: `f` ends it when the job is told to stop, or after that long.

## Order of the work

| Step | State |
|---|---|
| 1. The sketch solver checks for cancellation, and keeps what it found with the sketch (`Sketch.last`) rather than in globals | built 2026-12-23 |
| 2. `lib/jobs`, with text reflow moved onto it as its first user (now a part of canvas layout) | built 2026-12-23 |
| 3. Sketch previews and drags on a lane | built 2026-12-23, for every sketch tool ([tools.md](tools.md)) |
| 4. Final sketch edits: the Making state, and the degrees-of-freedom check after an edit | the Making state built 2026-12-23, for the same; the check not started |
| 5. 3D meshes, shading, G-code reading, glyph fields, the news and the desktop's settings onto lanes | built 2026-12-26, below |
| 6. Canvas layout | built 2026-12-23, below |
| 7. Undo by replay, saving, STEP export: timed first, those over a frame moved | timed 2026-12-23 ("Undo, saving and STEP export, timed"); undo made short 2026-12-24, on the event thread; a plan's files, STEP among them, on a lane 2026-12-24 (below); saving and the recovery log on a lane 2026-12-24 |

## The last six (built 2026-12-26)

Nothing outside `lib/jobs` starts a thread any more, and the test has no exceptions.

- **3D views** (`view3d/mesh_jobs.zig`) work from the canvas's layout as shown, held as a plan's files do. Working out each part's steps and slabs, which was the event thread's, is the job's too; the event thread copies only generated objects' meshes. Another document's build is stopped, not waited for. Waiting for one no longer draws the window over and over.
- **Shading** (`view3d/shade3d.zig`), **G-code** (`programs.zig`) and **glyph fields** (`glyphs.zig`) check as they go; glyphs whose faces changed are not wanted any more, and are stopped.
- **The news** (`motd.zig`) and **the desktop's settings** (`desktop.zig`) wait on something outside. Quitting waits for one request, or one answer of the desktop's (2 s at most).
- **Still to drain:** OCCT's sweeping and meshing of one part is stopped only between operations (0.6 s in a Debug build), and copying a large mesh or sorting its shading's tree goes some 0.2 s there.

## The canvas's layout

- When the document changes, `laying.update` posts a copy of it (`native.Copy`) to the layout lane. The job (`placing.Work`) lays out its own copy whole: threads followed from panel to panel to the end, every space and panel placed, the checks on them (`layout.laid.Setter.lay`). The setter keeps faces of its own and the renders made, so what did not change is not set again.
- `laying` stays up to a quarter of a frame for the answer when the last took no longer; so a short layout shows in the frame of its edit. A longer one shows when it is done, frames going on meanwhile, and edits made while one runs become one layout.
- Until then what was laid out last stands, fitted to the document as it is (`Laid.fit`): parents and tracks matched by id, what names something gone left out. So whatever reads `doc.state.solved` may index the document with it. What must not be old (exports, checks, files for a plan) asks `laying.current()`.
- A render dropped is freed only once no layout shown can hold it (`Labels.keep`, `bury`).
- `GRAVEN_LAYOUT_DELAY=ms` makes every layout that much longer, to try the app while one is under way.

Measured (ReleaseFast): 1500 runs set in 19 500 pieces take 28 to 34 ms to lay out, two frames the event thread no longer spends; it spends half a millisecond handing over the document and 4 to 5 fitting what stands. The examples were short already (a drag step 0.1 to 3 ms); handing over costs the event thread 0.2 to 0.6 ms.

The tool kit these serve: [tools.md](tools.md); its design: "Tool behaviours: a formal model (proposal)", https://claude.ai/artifact/M7WpM8r9Cr8QcKWmTra5bp.

## Copying the document

`layout.native.Copy` (`lib/format/native/copy.zig`, 2026-12-23) copies the document in memory, through gom4z's `Copier`: what writing it out and reading it back gives (a test compares the two for every example), without either. What a file does not hold is made again in `open`, on the job's thread. The canvas's layout and the canvas tools use it; nothing encodes the document to hand it to a thread.

Measured (ReleaseFast, the best of 100, in ms; before: encoding, then decoding):

| Document | Event thread, before | now (`take`) | The job, before | now (`open`) |
|---|---|---|---|---|
| hp15c | 1.20 | 0.28 | 1.13 | under 0.01 |
| pc-keyboard | 2.40 | 0.64 | 1.37 | 0.02 |
| hex-tiles | 1.18 | 0.16 | 3.81 | 3.18 |
| eurorack | 1.33 | 0.16 | 6.87 | 6.10 |
| 1500 runs of text | 1.14 | 0.50 | 1.23 | 0.23 |

What is left of `open` in hex-tiles and eurorack is making derived geometry again (`finishDecoded`), not copying.

## Undo, saving and STEP export, timed

2026-12-23, ReleaseFast, on a cloud machine, in ms; a frame at 60 Hz is 16.7. All of it runs on the event thread. The edits logged were cheap ones (the title set), so undo after dearer edits takes longer; the sketch is 50 joined segments, its edits drags. A sheet edit is undone by its inverse instead (not timed).

| Document | Undo after 10 steps | 100 | 500 | 2000 | Redo | Recovery log at 500 | at 2000 | A save's archive |
|---|---|---|---|---|---|---|---|---|
| hp15c | 5 | 17 | 71 | 257 | 0.8 | 9 | 34 | 10 |
| pc-keyboard | 7 | 29 | 124 | 461 | 2 | 8 | 23 | 55 |
| hex-tiles | 8 | 7 | 7 | 9 | under 0.1 | 7 | 24 | 5 |
| eurorack | 6 | 7 | 9 | 12 | under 0.1 | 6 | 19 | 4 |
| 1500 runs of text | 2 | 8 | 34 | 140 | 0.1 | 7 | 21 | 5 |
| the sketch | 5 | 54 | 262 | | 0.7 | 41 | | 3 |

- **Undo** decodes the checkpoint and replays every step but the last, each with its giving of IDs, sheets and constraints: it grows with the session. Folding the oldest steps into the checkpoint, past 2000 steps, replays too: 1000 steps took 20 to 250 ms, inside an edit.
- **A save** is the archive (written, deflated and hashed), then two synced writes, each read back. The writes were 0.4 to 1.7 ms each here; on a slow or network disk there is no telling, and the event thread waits.
- **The recovery log** is made on the event thread every 2 s while there are new steps (written on another): the checkpoint and all steps again each time. A sketch edit takes about 15 KB in it, most steps about 0.5 KB.
- **STEP** (`graven-fab`, the calls `writePlanFiles` makes): eurorack 21.5 s, HP-15C plate 19.0 s and keys 16.2 s, hex-tiles 0.05 s. Building the solids is 0.6 to 1.1 s of that; writing is the rest. Stack samples put about half of it in one of OCCT's repair passes before writing (`ShapeFix_SplitCommonVertex`). The files are 70 to 143 MB.

What to change:

1. Undo: `History.copies`, copies of the document kept along the log (built 2026-12-24), was taken out on 2026-12-26 (Mnemopyx: "I would rather make users wait for undo to replay than make copies of the document."). Undo replays from the checkpoint on the event thread: after 500 steps 116 ms for pc-keyboard and 40 for hp15c, after 2000 462 and 160. A copy-on-write object system is being designed to answer it.
2. Plan files and STEP: built 2026-12-24, `apps/gui/plan_files.zig` the job, in turn with other plans' (`.all`). The document may be edited, or another opened, meanwhile. Stop writing files (Properties) ends it: a STEP file is written beside and put in place once whole, so none is left in part. Quitting does the same.
   - **What it works from** (Mnemopyx, 2026-12-26: a copy of only what STEP needs, and no pause of the UI for it). The event thread hands over the canvas's layout as shown (`Laid.hold`, a count): the placement, and the copy of the document it was laid out from. Neither ever changes, so nothing is copied on the event thread, nothing is locked and no edit waits. The job copies out of it what the prints are made from (`produce.printsOf`: outlines, heights, colours, names and the 3MF's metadata), lets the layout go, and makes every 3MF and STEP from those alone. It no longer copies the document or lays it out again.
   - Cutters' and boards' drawings, sheets and beds (`produce.each`) read more of the document, so a plan with those keeps the layout until they are written; they come first, the prints after.
   - Asked while the canvas is still being laid out, it begins once that is done.
   - On the job's thread, ReleaseFast: copying the prints out 0.2 ms for eurorack and 4.7 ms for the HP-15C's plate and keys. Then, eurorack, HP-15C plate and keys: outlines joined by height 12, 27, 59 ms; solids 47, 215, 231 ms; written in 0.6 to 0.7, 2.4 to 2.5, 3.3 to 3.6 s (7, 24 and 37 MB).
   - The slow repair parts a vertex that two wires of one face share, which is rare; now a quick look says whether there is one, and only then is it asked for. The files are the same byte for byte but for their time stamp (eurorack, 98 MB: writing 22 s before, 10 s now).
   - It asks whether to stop through OCCT's progress (zparades `src/occt/hooks.cpp`), before each solid operation, and through the model's entities as they are written. **Two drains remain** in OCCT, each about as long as the file is big, for eurorack's some 4 s and 1 s: the graph and checks of the whole model it makes after the transfer (`IFSelect_WorkSession::ComputeGraph`), and letting the model go. Told to stop there, the work goes on that long before it ends; the event thread does not wait, but quitting would.
3. Done 2026-12-24, below. Saving and the recovery log on one lane.

## Saving and the recovery log (built 2026-12-24)

`apps/gui/saving.zig` is the job, `apps/gui/saver.zig` the event thread's side. One lane does saves, recovery logs and logs' removals in the order asked, so a log never comes after the save that made it stale.

- **A save** works from a copy (`native.Copy`): what is written is the document as it was when asked. The document stays unsaved until the file is written (`History.saveBegun`, `saveDone`), and what was done meanwhile stays unsaved after it. Asked again before it is done, the document is saved again after it.
- **Never half a file.** Told to stop, a save ends before it stages its copy, or goes through. Closing the document or Graven while its save is under way waits for it, with the window still drawn; a file being written is opened once it is whole.
- **The log** is made from the history lent to the job (`History.lend`): the list of steps is copied, the steps and the checkpoint are not, and stay until the last loan of them is given back (`Keep`), whatever becomes of the history.
- **On the event thread**, optimised: 1.3 to 1.7 ms for a save (70 to 137 ms and the disk on the lane), 0.1 to 0.15 ms for a log (4 to 6 ms on the lane), for the three examples with 500 steps done.
- **Still to drain:** encoding the archive is one pass without a check, and so is writing the file on a slow disk. Neither would be stopped if it could.

Found and mended with it:

- Every save after the first was refused as "changed elsewhere": the file's own SHA-256 was compared with its entries' key (`log_file.baseOf`).
- No recovery log was written for a document never saved, nor for one undone past its save (`History.savedInLog`).

## Files read, imported and exported (built 2026-12-26)

`apps/gui/files.zig` is the one way the GUI reads or writes a document's files (Mnemopyx, 2026-12-26: more on the common frameworks). A new import is a struct with `read` (on the lane) and `give` (on the event thread), handed to `files.read`; a new export one with `make` and `done`, handed to `files.write`. Its first lines have the pattern.

- **On it:** importing figures, images, reference images, sheets, workbooks, text, colours, machine programs and extensions; changed linked images taken again; opening documents, examples and recovered work, with their linked images; exporting SVG, drawings, sheets, workbooks, RTF, the 3D view and a self-contained part. (A plan's files and 3MF: `plan_files.zig`; saves and the recovery log: `saving.zig`.)
- **Two lanes**, one reading and one writing, each in the order asked: an import does not wait for a long export. What takes less than a quarter of a frame is given in the frame that asked; anything longer says "Reading …" or "Writing …" meanwhile.
- **An export is of the document as it was when asked:** from a copy (`files.Document`) or the layout shown (`Laid.hold`). The document may be edited, or another opened, while it is written.
- **An import is for the document it was asked for.** With another open by then it is not used, and that is said. What it was to go into (a sheet, a flow, a space) is held by ID. Nothing is given while something is being tried on the canvas.
- **Never half a file:** what `make` gives is written beside its place and moved there. OCCT writes its own files in place. Graven waits for what is being written before it quits.
- **Opening** throws nothing away: when work was begun while the file was read, it is not opened, and that is said.
- `lib/jobs/files_test.zig` refuses other reading and writing in `apps/gui`, but for the places it lists with their reasons (small files, and those read once at start).
- **Still to drain:** reading a document, decoding an image, parsing an SVG and OCCT's mesh files are one pass each without a check.
- **Still on the event thread:** what an import adds to the document (an action like any other), an image decoded when it is first drawn, and an extension's check when it is installed.
- **Measured** (release build, 2026-12-26): the longest frame importing a 9,000 × 9,000 PNG 9 ms (306 ms of work in the background). A table of five columns as a new worksheet: 89 ms at 1,000 rows, 135 ms at 4,000, two frames of 509 and 386 ms at 20,000 (adding it to the document, then taking its cells into the reactive model). An SVG of 60,000 shapes: one frame of 1.1 s, working out its ink for Properties.
