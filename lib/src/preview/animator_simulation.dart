import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../session/session.dart';

/// The graph being edited, run without the game: the engine's own
/// [AnimatorRuntime], stepped at the game's fixed step, its parameters set
/// by hand. What it decides lights the graph and plays in the preview, so
/// a graph can be tried without pressing Play — as Unreal's animation
/// preview does.
class AnimatorSimulation extends ChangeNotifier {
  /// A simulation of [session]'s graph, starting it over whenever the graph
  /// changes.
  AnimatorSimulation(this.session) {
    _stop = session.graph.watch(_graphChanged);
  }

  /// What is simulated.
  final AnimatorGraphSession session;

  /// The step the game's world runs at, which this steps at too, so exit
  /// times are reached on the same steps as in the game.
  static const double step = 1 / 60;

  late final void Function() _stop;
  AnimatorRuntime? _runtime;
  AnimatorGraph? _graph;
  double _owed = 0;
  final List<void Function(AnimatorOutput output, double dt)> _onStep = [];

  /// The parameters, as the simulation has them: set by hand, written by
  /// drivers, switched off by the transitions that take a trigger.
  final Map<String, Object> parameters = {};

  /// Whether it runs on its own ([advance]).
  bool playing = false;

  /// How fast it runs: 1 is the game's speed.
  double speed = 1;

  /// Seconds simulated since it last started.
  double time = 0;

  /// What the runtime decided at the last step; null before the first.
  AnimatorOutput? get output => _runtime?.output;

  /// The path of the state the layer at [layer] is in; null before.
  String? pathOf(int layer) {
    final layers = output?.layers;
    if (layers == null || layer >= layers.length) return null;
    final path = layers[layer].path;
    return path.isEmpty ? null : path;
  }

  /// Calls [listener] after each step, with what was decided and how long
  /// the step was — a preview that clocks a player on it.
  void addStepListener(
    void Function(AnimatorOutput output, double dt) listener,
  ) => _onStep.add(listener);

  /// Stops calling [listener].
  void removeStepListener(
    void Function(AnimatorOutput output, double dt) listener,
  ) => _onStep.remove(listener);

  /// The clips' lengths, from the session's clip source.
  AnimatorClips get clips => AnimatorClipLengths(session.clipLengths.value);

  void _graphChanged() {
    if (identical(session.graph.value, _graph)) return;
    _start();
    notifyListeners();
  }

  void _start() {
    final g = _graph = session.graph.value;
    _runtime = AnimatorRuntime(g, random: math.Random(1));
    // Values set by hand are kept while their parameter is still there,
    // and of a kind it reads.
    final kept = {
      for (final p in g.parameters)
        if (parameters.containsKey(p.name)) p.name: parameters[p.name]!,
    };
    parameters
      ..clear()
      ..addAll({for (final p in g.parameters) p.name: p.initialValue})
      ..addAll(kept);
    time = 0;
    _owed = 0;
    _step(0);
  }

  void _ensure() {
    if (_runtime == null || !identical(session.graph.value, _graph)) _start();
  }

  void _step(double dt) {
    final runtime = _runtime!;
    final out = runtime.step(parameters, dt, clips: clips);
    time += dt;
    for (final listener in [..._onStep]) {
      listener(out, dt);
    }
  }

  /// Moves on by [seconds] of real time, while [playing]: as many fixed
  /// steps as fit, at [speed].
  void advance(double seconds) {
    if (!playing) return;
    _ensure();
    _owed += seconds * speed;
    var steps = 0;
    // Never more than a second of steps at once (a stalled frame).
    while (_owed >= step && steps < 60) {
      _step(step);
      _owed -= step;
      steps++;
    }
    if (steps >= 60) _owed = 0;
    if (steps > 0) notifyListeners();
  }

  /// One step, played or not.
  void stepOnce() {
    _ensure();
    _step(step);
    notifyListeners();
  }

  /// Starts again from the graph's entries, the parameters as they are.
  void restart() {
    _ensure();
    _runtime!.restart();
    time = 0;
    _owed = 0;
    _step(0);
    notifyListeners();
  }

  /// Runs on its own, or stops.
  void setPlaying(bool value) {
    _ensure();
    playing = value;
    _owed = 0;
    notifyListeners();
  }

  /// Sets the parameter [name] to [value].
  void set(String name, Object value) {
    _ensure();
    parameters[name] = value;
    notifyListeners();
  }

  /// Sets the trigger [name]: the transition that takes it switches it
  /// off.
  void fire(String name) => set(name, true);

  @override
  void dispose() {
    _stop();
    _onStep.clear();
    super.dispose();
  }
}
