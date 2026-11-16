/// The Animator: animation state machines edited as a graph — states,
/// transitions, parameters and blend trees — for 2-D sprites and 3-D
/// models alike.
///
/// [AnimatorEditorModule] puts it in `just_game_engine_editor` as a
/// workspace for `.animator.json` files.
///
/// Design-time only, all of it. A game never imports this package: the
/// engine's `AnimatorSystem` plays the graphs it saves.
library;

export 'src/editor/editor.dart';
export 'src/module/module.dart';
export 'src/preview/preview.dart';
export 'src/session/session.dart';
