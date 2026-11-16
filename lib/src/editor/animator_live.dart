import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';

import 'animator_recording.dart';

/// An animator a running game has on the graph being edited: one the
/// Animator can light, and set the parameters of, while the game plays.
@immutable
class AnimatorLiveInstance {
  /// [animator], on the entity known by [id] and called [label].
  const AnimatorLiveInstance({
    required this.id,
    required this.label,
    required this.animator,
  });

  /// Which entity it is, the same from one look to the next: what the
  /// Animator keeps showing while it is there.
  final Object id;

  /// Its name, for the picker.
  final String label;

  /// Its animator. The Animator reads its `output` and writes only its
  /// `parameters` — what game code would set — never a saved field.
  final AnimatorComponent animator;
}

/// An event a live animator's state sent: a footstep, a hit frame.
@immutable
class AnimatorLiveEvent {
  /// [name], sent by the state at [path] on layer [layer] of [instance]'s
  /// animator, at [at] on its feed's clock.
  const AnimatorLiveEvent({
    required this.instance,
    required this.layer,
    required this.path,
    required this.name,
    required this.at,
  });

  /// The [AnimatorLiveInstance.id] of the animator that sent it.
  final Object instance;

  /// The layer's index: 0 is the base layer.
  final int layer;

  /// The state that sent it.
  final String path;

  /// What was sent.
  final String name;

  /// When, in seconds on [AnimatorLiveFeed.now]'s clock.
  final double at;
}

/// Where the Animator looks at a running game: the animators that run the
/// graph it has open, and what they have lately sent. The module hands
/// the Animator one on the editor's world; a test hands it its own.
abstract interface class AnimatorLiveFeed {
  /// The animators running the graph at [graphPath] — itself, or an
  /// override set on it — the one to show first first (the selected
  /// entity's). Empty while none is.
  List<AnimatorLiveInstance> instancesOf(String graphPath);

  /// The events the animator known by [instance] sent lately, oldest
  /// first.
  List<AnimatorLiveEvent> eventsOf(Object instance);

  /// Seconds now, on the clock [AnimatorLiveEvent.at] is on.
  double get now;

  /// What has been recorded of the animator known by [instance] — kept
  /// after it stops, until the next play-test — or null when nothing
  /// was.
  AnimatorRecording? recordingOf(Object instance);

  /// Whether [instance]'s animator is being recorded now.
  bool isRecording(Object instance);

  /// Starts recording [instance]'s animator every frame ([on]), or stops,
  /// keeping what was recorded.
  void record(AnimatorLiveInstance instance, {required bool on});
}
