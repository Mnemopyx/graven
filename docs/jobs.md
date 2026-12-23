# Work off the event thread

Mnemopyx, 2026-12-23:

- The event system stays responsive: it shares no thread with operations that block for more than about one monitor refresh.
- Long work, usually a loop, that checks for cancellation is fine. Long work that can only be left to drain is a problem, and is indicated as one.
- A slow solver skips frames rather than show every one in between.

`lib/jobs` (`graven_jobs`, imports nothing) is how. Its `root.zig` says how a job is written; `apps/gui/reflow.zig` is the example to copy, and `apps/gui/off_thread.zig` holds the GUI's host.

## The pieces

| Piece | What it does |
|---|---|
| `Lane(Work)` | a thread doing one kind of job. `post`, `take` and `cancel` are for the event thread and never wait for the work |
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
| 2. `lib/jobs`, with text reflow moved onto it as its first user | built 2026-12-23 |
| 3. Sketch previews and drags on a lane | built 2026-12-23 for the tools on the kit ([tools.md](tools.md)); the older ones as they move to it |
| 4. Final sketch edits: the Making state, and the degrees-of-freedom check after an edit | the Making state built 2026-12-23, for the same tools; the check not started |
| 5. 3D meshes, shading, G-code reading, glyph fields and the small ones (`known` in `threads_test.zig`) onto lanes, each checking | not started |
| 6. Undo by replay, canvas layout, saving, STEP export: timed first, those over a frame moved | not started |

The tool kit these serve: [tools.md](tools.md); its design: "Tool behaviours: a formal model (proposal)", https://claude.ai/artifact/M7WpM8r9Cr8QcKWmTra5bp.
