# Contributing to Just Animator Editor

Thank you for your interest in contributing to **Just Animator Editor**. Bug fixes, features, tests and documentation are all welcome.

---

## Table of Contents

- [Code of Conduct](#code-of-conduct)
- [Reporting Bugs and Suggesting Features](#reporting-bugs-and-suggesting-features)
- [Development Setup](#development-setup)
- [Working Against Unpublished Dependencies](#working-against-unpublished-dependencies)
- [How the Package Fits Together](#how-the-package-fits-together)
- [Running the Tests](#running-the-tests)
- [Coding Guidelines](#coding-guidelines)
- [Submitting a Pull Request](#submitting-a-pull-request)
- [Commit Message Convention](#commit-message-convention)
- [License](#license)

---

## Code of Conduct

This project follows our [Code of Conduct](CODE_OF_CONDUCT.md). By taking part you agree to its terms. Please report unacceptable behaviour to the maintainers.

---

## Reporting Bugs and Suggesting Features

Before opening an issue, search the [existing issues](https://github.com/just-unknown-dev/just-animator-editor/issues) and check that the problem happens on the latest version.

A bug report should have:

- a clear title;
- steps to reproduce, and what you expected instead of what happened;
- the output of `flutter --version`, and your operating system;
- whether the Animator was open inside `just_game_engine_editor` or as an `AnimatorGraphEditor` in your own app;
- the `.animator.json` that shows the problem, and the atlas (`.json`) or model (`.glb`, `.gltf`) its clips come from;
- for an undo bug, the edits in order and what Undo put back;
- for a layout bug, a screenshot and the window size.

Some bugs belong in a neighbouring package:

- An `.animator.json` that does not load, or loads wrongly, belongs in [just_game_engine_formats](https://github.com/just-unknown-dev/just-game-engine-formats/issues), which owns `AnimatorGraph` and its file format.
- A graph the Animator saved correctly that plays wrongly in a game belongs in [just_game_engine](https://github.com/just-unknown-dev/just-game-engine/issues): its `AnimatorSystem`, the sprite and model animation systems, and the bindings.
- A bug in the engine editor around the workspace — its window, the Assets dock, the built-in Animator dock — belongs in `just_game_engine_editor`.

For a feature, open an issue labelled **`enhancement`** that describes the problem it solves and how it should behave. What a graph can hold and how it plays is the format's and the engine's job, so a new field starts there and then gets its control here.

---

## Development Setup

| Tool | Minimum version |
|------|-----------------|
| Dart | 3.11.0 |
| Flutter | 3.47.1 |

`just_editor_core` and `just_game_engine` need Flutter 3.47.1 or later, so this package does too.

There is no app to run here: you work on the package and its tests. To try a change in the engine editor, add the package to a game's `dev_dependencies` with a `path:` to your clone, and register `AnimatorEditorModule()` as the [README](README.md) shows.

```bash
git clone https://github.com/just-unknown-dev/just-animator-editor.git just_animator_editor
cd just_animator_editor
flutter pub get
flutter test
```

If you're working from the Just engine monorepo, run every command from `plugins/just_animator_editor`.

---

## Working Against Unpublished Dependencies

The package depends on two `just_*` packages directly: `just_game_engine`, the runtime it edits for (with the format from `just_game_engine_formats`), and `just_editor_core`, the editor's module contract it plugs in through. When a change needs an unreleased version of one, check it out next to this repository and point this package at it with a `pubspec_overrides.yaml` in the repository root:

```yaml
# pubspec_overrides.yaml: local only, never commit it.
dependency_overrides:
  just_editor_core:
    path: ../just_editor_core
  just_game_engine:
    path: ../just_game_engine
  just_game_engine_formats:
    path: ../just_game_engine_formats
```

If one of their own dependencies is unpublished too, add an entry for it the same way. Do not change `pubspec.yaml` to a path dependency: the Asset Store refuses a package that depends on anything by path or git.

No other `just_*` package depends on this one. Games get it from the Asset Store, which puts it in the project's `plugins/` folder, links it, and registers its module from `just_store.json`; none of it may ship.

---

## How the Package Fits Together

| Path | Contents |
|------|----------|
| `lib/just_animator_editor.dart` | The one library. It exports the three features' barrels, whole |
| `lib/src/session/` | The graph being edited, without widgets: `AnimatorGraphSession` (the graph, undo, the clips its source offers, saving) and `AnimatorGraphSelection` |
| `lib/src/editor/` | `AnimatorGraphEditor`. Its parts are internal: the graph canvas, the inspector, the parameters panel and the fields they share |
| `lib/src/module/` | `AnimatorEditorModule`: the workspace and the Assets dock's actions |
| `just_store.json` | The Asset Store manifest: an `editor-extension` whose module is `AnimatorEditorModule`, with `editorOnlyLibraries: ["*"]`, so none of it may reach a release build |
| `test/` | The tests, mirroring `lib/src/` |

A few rules hold the package together. Keep them:

- **The graph format belongs to `just_game_engine_formats`.** `AnimatorGraphSession` edits an immutable `AnimatorGraph` and saves it with `encode()`; it never writes JSON of its own. A new field is added to the format first, then gets its control here.
- **Every change is one undo step.** An edit builds a new graph and hands it to the session; a node drag is one step.
- **Files only where they may go.** A package's graph (`packages/<name>/…`) is read from wherever the package is, and nothing is written in pub's shared cache or outside the project.
- **The store's names are fixed.** `just_store.json` names `AnimatorEditorModule` in `package:just_animator_editor/just_animator_editor.dart`, and the store's generated `store_modules.g.dart` calls `AnimatorEditorModule()`. Keep the class, the library and a constructor that needs no arguments. Keep `version` in `just_store.json` equal to the one in `pubspec.yaml`.

---

## Running the Tests

Run every command from the repository root: `test/library_layout_test.dart` and `test/library_boundary_test.dart` read `lib/` from disk.

```bash
flutter test
```

`test/library_layout_test.dart` checks the layers (`session` → `editor` → `module`), barrels and `@internal`s. `test/library_boundary_test.dart` fails if `lib/` imports a `src/` file of the engine or the editor core, or anything of the host editor.

---

## Coding Guidelines

- **Formatting.** `dart format --output=none --set-exit-if-changed lib test` must report no changes.
- **Analysis.** `flutter analyze` must report no issues: `flutter_lints`, and `public_member_api_docs`.
- **Design time only.** Nothing here ships in a game, and the library imports `dart:io`. Code a game needs at run time belongs in `just_game_engine`.
- **Look.** Build on `just_editor_core`'s kit (`package:just_editor_core/kit.dart`) and draw in `EditorTheme`'s colours.
- **Documentation.** Give every public API a `///` doc comment, describe user-visible changes in [CHANGELOG.md](CHANGELOG.md), and update [README.md](README.md) when the public API changes.
- **Tests.** A bug fix comes with a test that fails without it.

---

## Submitting a Pull Request

1. Create a topic branch from `main`.
2. Make your change, following the [Coding Guidelines](#coding-guidelines).
3. Check that `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze` and `flutter test` pass.
4. Commit with a [conventional commit message](#commit-message-convention).
5. Open a pull request against `main`: say what changed and why, and list any unpublished `just_*` version it needs.

---

## Commit Message Convention

We use [Conventional Commits](https://www.conventionalcommits.org/): `<type>(<scope>): <short summary>`, with the types `feat`, `fix`, `docs`, `refactor`, `perf`, `test` and `chore`. Use the area as the scope: `session`, `canvas`, `inspector`, `parameters` or `module`. Mark a change that breaks the public API with `!` and a `BREAKING CHANGE:` footer.

---

## License

By contributing to Just Animator Editor you agree that your contributions will be licensed under the [BSD-3-Clause License](LICENSE).
