# Terminology: views, viewports, spaces, panes, context, insets

Decided by the owner on 2026-12-04 (blueprint: "Windows, panes, views and display", section "Viewports, spaces, views, panes and context"). Use these words in the interface, in docs and in new code.

| Term | Meaning |
|---|---|
| **View** | A screen-split region of the main window. It shows one selected viewport. At most one view holds the active viewport. |
| **Viewport** | A tab in a view. It shows all or part of one space. |
| **Space** | What a viewport shows: a canvas, a sketch, a sheet, a 3D view, a manufacturing view, and more to come. |
| **Workspace** | A space that allows editing (a canvas, a sketch). The 3D view is a space but not a workspace. "Space" is fine as the short form. |
| **UI pane** | An area of pure widgets (checkboxes, menus, Properties, Browser). Not a space. |
| **Active viewport** | At most one at a time. The current tools reflect and act on it. |
| **Context** | What the active viewport and the current tools share: the active viewport's space, its selection and the tool settings that follow them. |
| **Inset** *(decided 2026-12-04)* | A placed, live, read-only view of another space (or of a sketch) inside a space, at a scale, like a detail inset in an atlas. Formerly "view" / "viewport"; `model.Inset` and `model.SketchInset` (were `SpaceView`, `SketchView`). |
| **Margin** | What the prototype's body, face and slot "insets" are now called in the interface (`prototype.body-margin-*`, `face-margin-*`, `slot.*.margin-*`, Redraw from margins). |

## Persistent names kept

The file format and the op log store field and action names, so these keep their old names until a format alias exists: `Space.views`, `Space.sketch_views`, `TilePrototype.body_inset`/`face_inset`, a track's `place.inset`, and the actions `addView`, `moveView`, `setViewScale`, `removeView`, `addSketchView`, `moveSketchView`, `removeSketchView`. The GUI's context tag `.view` (an inset chosen) is internal.

## Renamed on 2026-12-04

Interface: insets (Properties heading, Place an inset here/in …, Remove inset, Insets of it, Insets count), margins for prototypes, "Find a space", "This view", "Close this viewport", "2D / 3D viewport (beside)", "No more viewports fit", tab and split tooltips. Element ids: `view.*` → `inset.*`, `sketch-view.*` → `sketch-inset.*`, `sketch.place-an-inset-here`, `sketch.insets`. Code: `Inset`, `SketchInset`, `insetAt`, `insetBox`, `insetWindow`, `insetProperties`, `placeInset`, `placeInsetButtons`, `moveInsetKey`, `showSpaceViewport`, `closeSpaceViewports`.

## Still to rename

`views.zig`'s `View` (a viewport) and `max_views`; the `views.*` element ids and the `view` key mode; "Zoom to context" and "Reveal the context"; "frame" for work area (its own rename); the model's `Space` covering only the canvas and frames.

## Where the words clashed (before 2026-12-04)

| Today | Where | Becomes |
|---|---|---|
| "window" for a split | UI labels (`views`, `views.tabs`, `views.split-across`, `views.contexts.*`, `views.parts`) | view |
| "view" for a tab | `views.zig` (`View`, `max_views`), UI labels, `showSpaceView`, `closeSpaceViews` | viewport |
| "context" for what a tab shows | "Zoom to context", "Reveal the context", "Find a context", "A context to show in this window", `views.contexts` | space |
| "view" for a placed view | `SpaceView`, `Space.views`, "Place a view here", "Remove view", "Place a view in …", `view.place-in.*` | inset (pending) |
| `Space` covers only the canvas and frames | `lib/layout/model.zig` | the model's spaces are a subset of the new "space" (sheets, sketches, plans are spaces too) |
| "3D view", "manufacturing view" as space names | menus, docs | still allowed as space types, but "view" now also means a split region |
| `SpaceView.window` | model field: the part of the source shown | fine in code; say "extent" in the UI |
| "inset" for margins | prototype body, face and slot insets (`prototype.*inset*`), "Redraw from insets"; inward offset in `lib/geom` | rename the prototype ones to "margin" if "inset" is adopted |
