// A running game for the Animator's tests: animators made by hand, their
// outputs from the engine's runtime, stepped when the test says.
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_game_engine/just_game_engine.dart';

/// A feed of animators, and the runtimes that decide their outputs.
class FakeLiveFeed implements AnimatorLiveFeed {
  /// Animators running each graph, by its path.
  final Map<String, List<AnimatorLiveInstance>> running = {};

  /// Events by animator.
  final Map<Object, List<AnimatorLiveEvent>> events = {};

  @override
  double now = 0;

  final Map<Object, AnimatorRuntime> _runtimes = {};

  /// Starts an animator called [label] on [graph] (saved at [path]), in its
  /// entry — or in [state].
  AnimatorComponent run(
    String path,
    AnimatorGraph graph,
    String label, {
    String? state,
  }) {
    final animator = AnimatorComponent(graphPath: path);
    final runtime = AnimatorRuntime(graph);
    if (state != null) runtime.jumpTo(state);
    animator.output = runtime.step(
      animator.parameters
        ..addAll({for (final p in graph.parameters) p.name: p.initialValue}),
      0,
    );
    animator.currentState = animator.output!.base.path;
    _runtimes[label] = runtime;
    (running[path] ??= []).add(
      AnimatorLiveInstance(id: label, label: label, animator: animator),
    );
    return animator;
  }

  /// Steps the animator called [label] by [dt] seconds.
  void step(String label, double dt) {
    final live = running.values
        .expand((l) => l)
        .firstWhere((i) => i.id == label);
    live.animator.output = _runtimes[label]!.step(live.animator.parameters, dt);
  }

  @override
  List<AnimatorLiveInstance> instancesOf(String graphPath) =>
      running[graphPath] ?? const [];

  @override
  List<AnimatorLiveEvent> eventsOf(Object instance) =>
      events[instance] ?? const [];

  /// Recordings by animator, as a test fills them.
  final Map<Object, AnimatorRecording> recordings = {};

  /// Which animators are being recorded.
  final Set<Object> recording = {};

  @override
  AnimatorRecording? recordingOf(Object instance) => recordings[instance];

  @override
  bool isRecording(Object instance) => recording.contains(instance);

  @override
  void record(AnimatorLiveInstance instance, {required bool on}) {
    if (on) {
      recordings[instance.id] ??= AnimatorRecording();
      recording.add(instance.id);
    } else {
      recording.remove(instance.id);
    }
  }

  /// Records a frame of every animator being recorded, at [now].
  void recordFrame() {
    for (final id in recording) {
      final live = running.values
          .expand((l) => l)
          .firstWhere((i) => i.id == id);
      recordings[id]!.add(
        AnimatorFrame.of(now, live.animator.output!, live.animator.parameters),
      );
    }
  }
}
