# Just Animator Editor

The Animator for `just_game_engine`: the animation state machine that decides which clip a character plays, edited as a node graph — Unity's Animator window, with the best of Unreal's animation tools. One graph drives a 2-D sprite or a 3-D model alike. It opens inside `just_game_engine_editor` as a large window over the level (full screen is a button away), and what it saves is plain JSON the engine plays: `.animator.json` graphs, `.animoverride.json` override sets and `.animaction.json` actions. None of it ships in your game.

## Adding it to the editor

Installed from the Asset Store, it is registered for you: the store adds it to the project as a dev dependency and lists `AnimatorEditorModule` in the generated `lib/editor/store_modules.g.dart`. In a project without the store, hand it to the editor yourself:

```dart
// lib/main_editor.dart — never lib/main.dart
import 'package:just_animator_editor/just_animator_editor.dart';

final plugin = await JustGameEditorPlugin.register(
  engine: engine,
  modules: [AnimatorEditorModule()],
);
```

The **Animator** button on the play toolbar, after the sprite, input and interface editors', opens the graph the selected entity's Animator runs — else the graph last opened, else the project's first, else a new one. In the Assets dock you get:

- **Edit in Animator** on `.animator.json` files (double-click works too), **Edit override set** and **Edit action** on theirs;
- **New Animator** and **New action (montage)** on `assets/` and any folder in it; a new graph offers to start from a template — empty, a 2-D character, or 3-D locomotion with an Action layer;
- **New override set** on a graph: its logic, other clips, saved beside it;
- **Create Animator from its clips** on an atlas or a 3-D model: a state for each clip.

Opened on no folder, new files go in `assets/animators/` (`AnimatorEditorModule(graphFolder: …)` changes that). The Animator component gets an **Edit in Animator** button in the inspector, and its one-line summary names the graph and the state.

The game needs the files as assets:

```yaml
# pubspec.yaml
flutter:
  assets:
    - assets/animators/
```

## Playing a graph in the game

```dart
AnimatorComponent(
  graphPath: 'assets/animators/hero.animator.json',
  faceVelocity: true, // flip a sprite to face where it is going
),
```

beside a `SpriteAnimationComponent` (a 2-D sprite) or a `ModelComponent` and an `AnimationPlayerComponent` (a 3-D model). The engine's `AnimatorSystem` runs it. `graphPath` may name an override set instead: the graph it names runs with its clips.

## The graph

The graph is drawn the way Unreal draws Blueprints: each state a node with a title bar in its kind's colour, rows of what it plays, and an in pin and an out pin. States play a clip each. Transitions are wires from one state's out pin to the next's in pin — drag from the out pin to make one — taken when all their conditions hold; **Any State** leads somewhere from wherever the machine is; **exit time** waits for the clip before leaving. Conditions test parameters — and a parameter can be *bound*, so it fills itself in from the entity:

| Binding | From |
|---|---|
| `velocityX`, `velocityY`, `speed`, `speedX`, `speedY` | `VelocityComponent` |
| `health`, `healthFraction`, `alive` | `HealthComponent` |
| `grounded`, `rising`, `falling`, `justLanded`, `invulnerable` | `just_platformer_kit` |
| `planarSpeed`, `grounded`, `jumping`, `falling`, `crouching`, `striking`, `inCombat` | `just_third_person_kit` |

Anything else your game sets itself: `animator.setTrigger('attack')`. Your own bindings are one line: `engine.context.animatorBindings.register('ammo', (e) => …)`; a binding of another kind than its parameter is among the problems, and so — in the Problems dock — is one nothing registers.

What else a graph holds:

- **Layers** (the Layers tab): machines over the base layer, by a weight or a parameter, over what is below or added to it, through a mask of bones (3-D). A sprite shows the topmost layer that plays something. A layer can be a **slot** for actions, below.
- **Sub-state machines**, opened with a double-click and left by the breadcrumb, each with its own entry (and conditional entry transitions) and an **Exit**; **conduits**, branch points a transition passes through; **aliases**, a scoped Any State; and **comments**, boxes that group nodes.
- **Transitions**: offset, duration in seconds or of the clip, a curve, interruption (by the next state's transitions, the current one's, both, ordered or not), mute and solo, exit time once or every loop. The transition timeline shows the two clips with exit time, duration and offset to drag.
- **States**: a speed and a speed parameter, a cycle offset (or a parameter), tags game code asks about (`animator.hasTag('attack')`), **events** sent as the clip passes a moment (a footstep: `AnimatorSystem.events`), **windows** open over a stretch (a hit: `animator.isWindowOpen('hit')`), **drivers** that set parameters on entry or exit, and **behaviours** — game code registered by id (`context.animatorBehaviours`; the platformer kit's *Lock movement*), with settings edited per state.
- **Blend trees**: 1-D, 2-D simple and freeform directional, freeform cartesian, and direct, nested; the blend space shows the motions and a dot to drag. On a 3-D model, **Thresholds from root speed** lays out a 1-D tree by how fast each clip moves the root.
- **Root motion** (3-D, the Layers tab): the clips move the character by how far their root bone travels — along the ground, or every way — for an animator with **Root motion** on. A character body is moved through physics.

The clips offered come from the graph's **Clips from**: an atlas (`hero.json`) or a 3-D model (`hero.glb`, `hero.gltf`), read as the game reads them. A state that plays a clip the source lacks is among the problems in the header, which lead to where each is.

## Trying it

**Simulate** opens a pane under the graph that runs it without the game, at the game's fixed step: sliders, switches and Fire buttons set the parameters, and it plays on the atlas or the model — a 3-D model walks by its root motion, a trail behind it.

While the game plays in the editor, the graph lights what an entity running it does — the selected one, or one picked in the header: each layer's state with its progress, a crossfade along its wire, a blend's shares. The **Live** pane sets its parameters for that run, lists the events it sends, and **records** it: the rewind strip shows each layer's states, the parameters as curves and the events as ticks, and scrubbing it lights the moment on the graph — the game goes on. What was recorded stays to scrub once the game stops.

## Override sets and actions

An **override set** (`.animoverride.json`, Unity's Animator Override Controller) is a graph's logic with other clips: a table of the graph's clips and what plays in their place, **Match by name**, and the Simulate pane playing the result.

An **action** (`.animaction.json`, Unreal's montage) is a clip game code plays on a slot layer over whatever the states are doing: `animator.playAction('assets/animators/slash.animaction.json')`, or a clip by name. It fades in and out, sends events, opens windows, and plays its **sections** in turn — each going on to the next, or looping, or to the one game code says (`animator.setNextSection('finish')`, a combo pressed in time). `AnimatorSystem.actionEnded` says when it is over.

## Files

Each file is written whole or not at all (through the editor's own `ProjectFiles`), so a save that fails half-way leaves the old one. A new file is offered a name nothing else has, and the Animator asks before it writes over another.

A package's graph, keyed `packages/<name>/…` as the game loads it, opens from wherever the package is — an Asset Store item's folder, a checkout beside the game, pub's cache. One in pub's cache is shared by every project and is read-only: the Animator says so when it opens and refuses to save it; copy it into the project to change it. It never writes a path that leaves the project.

## Using it on its own

`AnimatorGraphEditor`, `AnimatorOverrideSetEditor` and `AnimatorActionEditor` are ordinary widgets and run without the game editor (they use `just_editor_core`'s keys, fields and graph canvas); `AnimatorGraphSession`, `AnimatorOverrideSetSession` and `AnimatorActionSession` are the files being edited, with their undo and saving, and no widgets. `AnimatorSimulation` runs a graph with the engine's own runtime; an `AnimatorLiveFeed` of your own lights a game the editor isn't running.

Every library of this package is design-time only: the store keeps all of them out of a game's code, and the game needs none of them — the engine plays what the Animator saves.

## History

The Animator was part of `just_sprite_editor` (Sprite Studio) in its 0.1.0-beta.1, and moved here from Sprite Studio 0.2.0-beta.1 on, so 3-D graphs no longer live in a sprite tool.
