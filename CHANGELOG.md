# Changelog

## 0.1.1-beta.1

For just_game_engine 2.3: it installs beside just_game_engine_editor 0.2.2, which needs just_graphics_engine 0.3. The editor itself has not changed.

Requires just_game_engine ^2.3.0, just_graphics_engine ^0.3.0 and just_editor_core ^0.2.1. A game on engine 2.1 or 2.2 keeps 0.1.0-beta.1.

## 0.1.0-beta.1

The first release: the Animator, moved out of `just_sprite_editor` into a plugin of its own and grown to Unity's Animator window with the best of Unreal's tools, for 2-D sprites and 3-D models alike.

Requires just_game_engine ^2.1.0 (animator graph format 3) and just_editor_core ^0.2.0 (its graph canvas), and — in `just_store.json` — just_game_engine_editor ^0.2.0.

### Added

- **2-D skeletons**: a graph whose "Clips from" names a `.skeleton2d.json` (made in Rig Studio) offers the skeleton's own clips, and Simulate plays the graph on it as the game does — crossfades, blends and layers through the engine's bone player, the skeleton's IK, its parts drawn by the engine.
- **Masks and other models' clips** (with Rig Studio, `just_rig_editor`): a layer's mask can be a bone mask file (**Mask file**, with **New…** and **Edit…**, which open it in Rig Studio — or say to add it from the Asset Store), still a list of bones, and **turned in the model's space**; a missing mask file is a problem. A state on a 3-D model can play any of the project's other models' clips (`walk · mannequin.glb`, saved as `assets/models/mannequin.glb#walk`): the preview, as the game, moves it over by bone name or retargets it.
- **Mirrored**: a state's inspector, each blend motion and an action can play their clip with left and right swapped — a left punch from a right one.
- `AnimatorEditorModule`: a button on the play toolbar after the sprite, input and interface editors' (order 103), which opens the selected entity's graph, else the last one opened, else the project's first, else a new one (`openFromToolbar`); the `animator.graph` workspace for `.animator.json` files (order 100, so it opens them even beside an older Sprite Studio that still claims them), `animator.override_set` for `.animoverride.json` and `animator.action` for `.animaction.json`; **Edit in Animator**, **Edit override set**, **Edit action**, **New Animator**, **New action (montage)**, **New override set** (on a graph) and **Create Animator from its clips** (on an atlas or a model) in the Assets dock. New files opened on no folder go in `assets/animators/` (`graphFolder`). The Animator component's inspector gets **Edit in Animator** and a summary; the Problems dock, parameters bound to what nothing registers and override sets borrowing a graph that is not there.
- **The graph window** (`AnimatorGraphEditor`, on core's `GraphCanvas`): pan and zoom with buttons for them, framed when a graph, a layer or a sub-machine opens; box select and multi-drag; a minimap while part of the graph is off the canvas; nodes drawn like Unreal's Blueprint nodes — a title bar in their kind's colour (states blue, the entry state orange, blend trees violet, sub-machines grey), rows of what they hold (the clip or the blend, the speed, whether it loops), an in pin and an out pin — that warn of a clip the source lacks; transitions as wires from out pin to in pin, made by dragging from an out pin, going back round the nodes rather than through them; Entry, Any State and Exit standing clear of any node; an ANIMATION mark in the corner; sub-machines opened by double-click and left by the breadcrumb, conduits, aliases, comments, copy / paste / duplicate, clips dragged in as states, context menus, and problems that lead to their node. Side tabs **Layers** (weight or a parameter, blending, a mask, slots, order, root motion), **Parameters** (two rows each: a type badge to change it, the name, what it starts at, the binding; added by type) and **Clips**, each with its count; the inspector edits every kind of node and every format 3 field, with the transition timeline and the blend space. New graphs start from a template (`AnimatorTemplate`).
- **Simulate**: the graph run without the game by the engine's own runtime at the fixed step (`AnimatorSimulation`), its parameters set by hand, played on the atlas (`AnimatorSpriteStage`) or the model (`AnimatorModelStage`, the editor's orbit view; root motion walks it, with a trail). Every stage has the preview look all preview windows share (core's `PreviewLook`): a light black backdrop, a ground grid under a model, and a grid with a ground line under a sprite or a 2-D skeleton. A spinner shows while the model, atlas or skeleton is read.
- **Live**: while the game plays, an entity running the graph (the selected one, or one picked) lit per layer — state, progress, crossfade, a blend's shares — with its parameters set for the run and its events listed (`AnimatorLiveFeed`); **records** it, and the rewind strip scrubs back through it (`AnimatorRecording`, `AnimatorFrame`), during the game and after.
- **State behaviours** in the inspector, from the game's `context.animatorBehaviours`, with their settings.
- **Override sets** (`AnimatorOverrideSetEditor`, `AnimatorOverrideSetSession`): a clip table, Match by name, a preview of the result.
- **Actions** (`AnimatorActionEditor`, `AnimatorActionSession`): clip, fades, slot, sections, events, windows, a strip of them over the clip, and a preview.
- **Thresholds from root speed** for a 1-D blend on a 3-D model (`AnimatorGraphSession.thresholdsFromRootSpeed`).
- `AnimatorGraphEditor`, `AnimatorGraphSession` and `AnimatorGraphSelection`, moved from `just_sprite_editor` (which no longer has them from its 0.2.0-beta.1), under `lib/src/session/` and `lib/src/editor/`.
- `test/library_layout_test.dart` (layers `session` → `preview` → `editor` → `module`) and `test/library_boundary_test.dart` (the engine and the editor core through their public libraries, never the host editor).

### Changed from `just_sprite_editor` 0.1.0-beta.1

The Animator shipped in Sprite Studio 0.1.0-beta.1. Coming from there:

- The workspace id is `animator.graph` (was `animator_graph`), the actions are `animator_editor.edit` and `animator_editor.new` (were `sprite_studio.edit_animator` and `sprite_studio.new_animator`), "New Animator" is offered on any folder under `assets/` (was the sprites folder only), and a new graph's default folder is `assets/animators` (was `assets/sprites`).
- **Breaking:** `GraphSelection` → `AnimatorGraphSelection`. A transition is selected by the states it joins: `AnimatorGraphSelection.transition(from, to)` (was `transition(int index)`), `AnimatorGraphSelection.of(transition)`; `transitionIn(graph)` gives its index, `isIn(graph)` whether it is still there. Its fields are `state`, `from` and `to` (was `transition`).
- **Breaking:** `AnimatorGraphSession.g` is gone: use `graph.value`. `clipNames()` is gone, and `readClipNames()` returns a `Future`. Clip names are in the `clips` signal, which `refreshClips()` reads again — away from the UI thread — when the clip source's path, time or size changed.
- **Breaking:** an atlas's clips are the ones the engine's own `AtlasParser` finds: an atlas whose `meta.app` is not Aseprite's offers no clips from `frameTags`, a tag over frames the atlas lacks is no clip, and a grid sheet's `clips` are read. A glTF animation named `""` is not offered. A 3-D model's clips are the ones the engine's `modelClipNamesOf` names, as a game loading the model names them; `AnimatorGraphSession.modelClipNames` is gone.
- **Breaking:** `arrowBetween` is private.
- The header is core's `WorkspaceHeader`: full screen is "Fill the editor" / "Back to a window". A new graph's name prompt takes letters, digits, `_` and `-` only, and Save is its button.
- Added to `AnimatorGraphSession`: `clips`, `refreshClips()`, `clipProblems()` (a state playing a clip the source lacks — counted in the header's problems), `renameDuplicates()` (and a header button when names repeat), `changeParameterType()`, `setParameterDefault()`, `nonFiniteField()`, `whyNotWritable()`, `isReservedStateName()`, `entryNode`, `maxUndoSteps`. The parameters panel has **Starts at**: a parameter's default, a number or true/false.
- Keys go through core's `WorkspaceKeyScope`; unsaved work is asked about with `mayLeaveUnsaved`; saves go through `ProjectFiles`, one at a time; clip sources are read and parsed off the UI thread.

### Fixed since `just_sprite_editor` 0.1.0-beta.1

- The 3-D preview frames its model whole. It turned the model's axes twice when adding it, so the box it framed lay under the ground and a tall model showed only its legs.
- The 3-D preview poses its model and draws its trail from a ticker of its own, before the frame paints. It used to ask for a repaint while the frame was painting, an error Flutter throws in a debug build, every frame, which left the editor not responding.

- Renaming a state that played the clip of its own name — every state "Add a state for every clip" makes — kept it playing the clip of its *new* name, which the atlas does not have. The old name is now written into its clip.
- `Infinity`, `NaN` and `1e400` were taken by the number fields, and from then on every save failed with an error naming no field. The fields refuse them, and a save names the field at fault.
- A package graph in pub's shared cache was saved into the cache. It is read from the package, said to be read-only, and never written there or outside the project.
- After typing in a field, a click on the graph left the keys with the scope around the workspace: Ctrl+Z and Delete did nothing until another click.
- In a file with two states (or parameters) of one name, an edit, a drag or a delete changed both: it reaches the first now.
- A state could be renamed `*`, which a saved transition reads as Any State; `*` and the canvas's Entry are refused as state names.
- Undo during a node drag took back the step before the drag; it takes back the drag now. A selected transition stays the one picked across an undo that brings back one before it.
- Changing a parameter's type dropped its default.
