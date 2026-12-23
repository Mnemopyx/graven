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
| `Work.order` | `.newest`: a job posted replaces one waiting, and does not stop the one running. `.all`: each is done, in order |
| `Task` | what a job checks with: `check()` on each pass of a loop, `at("…")` to say what it is at, `hook` for a library's own stop (zparades' `Stop`: `Sketch.stop`, `solve.Problem.stop`) |
| `Host` | what all lanes share. It times the gaps between checks; one longer than a frame (ten in a Debug build) is a `Drain`, told once by name: on standard error, and in the Log pane in developer mode |

## Rules

1. Anything that may take longer than a frame is a job on a lane. Nothing else starts a thread: `lib/jobs/threads_test.zig` searches the sources (`zig build jobs-test`, and in `zig build test`). Its list of older ones only shrinks.
2. A job works from its own copies. It touches no global the event thread changes.
3. A result nobody wants any more is dropped by the lane. `cancel` when the document or the question changes.
4. `deinit` is the one call that waits, at the end of the program.

## Order of the work

| Step | State |
|---|---|
| 1. The sketch solver checks for cancellation, and keeps what it found with the sketch (`Sketch.last`) rather than in globals | built 2026-12-23 |
| 2. `lib/jobs`, with text reflow moved onto it as its first user (now a part of canvas layout) | built 2026-12-23 |
| 3. Sketch previews and drags on a lane | built 2026-12-23, for every sketch tool ([tools.md](tools.md)) |
| 4. Final sketch edits: the Making state, and the degrees-of-freedom check after an edit | the Making state built 2026-12-23, for the same; the check not started |
| 5. 3D meshes, shading, G-code reading, glyph fields and the small ones (`known` in `threads_test.zig`) onto lanes, each checking | not started |
| 6. Canvas layout | built 2026-12-23, below |
| 7. Undo by replay, saving, STEP export: timed first, those over a frame moved | not started |

## The canvas's layout

- When the document changes, `laying.update` posts it, encoded, to the layout lane. The job (`placing.Work`) lays out its own copy whole: threads followed from panel to panel to the end, every space and panel placed, the checks on them (`layout.laid.Setter.lay`). The setter keeps faces of its own and the renders made, so what did not change is not set again.
- `laying` stays up to a quarter of a frame for the answer when the last took no longer; so a short layout shows in the frame of its edit. A longer one shows when it is done, frames going on meanwhile, and edits made while one runs become one layout.
- Until then what was laid out last stands, fitted to the document as it is (`Laid.fit`): parents and tracks matched by id, what names something gone left out. So whatever reads `doc.state.solved` may index the document with it. What must not be old (exports, checks, files for a plan) asks `laying.current()`.
- A render dropped is freed only once no layout shown can hold it (`Labels.keep`, `bury`).
- `GRAVEN_LAYOUT_DELAY=ms` makes every layout that much longer, to try the app while one is under way.

Measured (ReleaseFast): 1500 runs set in 19 500 pieces take 28 to 34 ms to lay out, two frames the event thread no longer spends; it spends 1.3 to 2.9 ms handing over the document and 4 to 5 fitting what stands. The examples were short already (a drag step 0.1 to 3 ms) and gain nothing: handing over costs the event thread 1.2 to 3.5 ms, and with the copy read (up to 6.6 ms) their layouts can come one frame later than before. Left to do: a cheaper copy than encoding the document, whose cost grows with it.

The tool kit these serve: [tools.md](tools.md); its design: "Tool behaviours: a formal model (proposal)", https://claude.ai/artifact/M7WpM8r9Cr8QcKWmTra5bp.
