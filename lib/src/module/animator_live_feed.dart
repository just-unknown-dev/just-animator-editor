import 'dart:async';
import 'dart:convert';

import 'package:just_editor_core/just_editor_core.dart';
import 'package:just_game_engine/just_game_engine.dart' as jge;
import 'package:meta/meta.dart' show internal;

import '../editor/editor.dart';

/// The Animator's look at the editor's world while a play-test runs: the
/// animators on a graph — named directly, or through an override set on
/// it — the selected entity's first, and the events their states send,
/// heard from the world's animator system as they are sent.
@internal
class ScopeAnimatorLiveFeed implements AnimatorLiveFeed {
  ScopeAnimatorLiveFeed(this.scope);

  /// The editor looked at.
  final EditorScope scope;

  /// How many events are kept for each animator.
  static const int kept = 24;

  final Stopwatch _clock = Stopwatch()..start();
  jge.AnimatorSystem? _heard;
  StreamSubscription<jge.AnimatorEventSignal>? _listening;
  final Map<Object, List<AnimatorLiveEvent>> _events = {};
  final Map<String, String?> _graphOfSet = {};

  // What is recorded, by instance; what is being recorded now, and the
  // events heard for it since its last frame.
  final Map<Object, AnimatorRecording> _recordings = {};
  final Map<Object, jge.AnimatorComponent> _recording = {};
  final Map<Object, List<String>> _unrecorded = {};
  bool _playing = false;

  @override
  double get now => _clock.elapsedMicroseconds / 1e6;

  /// Listens to the animator system of the world being edited, following
  /// it when it is replaced. Called every editor tick.
  void update() {
    final system = scope.world.getSystem<jge.AnimatorSystem>();
    if (!identical(system, _heard)) {
      _listening?.cancel();
      _heard = system;
      _listening = system?.events.listen(_hear);
    }
    _recordFrames();
  }

  /// A frame of every animator being recorded, while the game runs.
  void _recordFrames() {
    if (_recording.isEmpty || !scope.isPlayTesting.value) return;
    final at = now;
    for (final MapEntry(key: id, value: animator) in _recording.entries) {
      final out = animator.output;
      if (out == null) continue;
      _recordings[id]?.add(
        AnimatorFrame.of(
          at,
          out,
          animator.parameters,
          events: _unrecorded.remove(id) ?? const [],
        ),
      );
    }
  }

  void _hear(jge.AnimatorEventSignal e) {
    final list = _events.putIfAbsent(e.entity.id, () => []);
    list.add(
      AnimatorLiveEvent(
        instance: e.entity.id,
        layer: e.layer,
        path: e.path,
        name: e.name,
        at: now,
      ),
    );
    if (list.length > kept) list.removeAt(0);
    if (_recording.containsKey(e.entity.id)) {
      (_unrecorded[e.entity.id] ??= []).add(e.name);
    }
  }

  /// A play-test started or stopped: what was heard is forgotten. What
  /// was recorded stays to be scrubbed once it stops, and goes as the
  /// next starts.
  void playStateChanged() {
    final playing = scope.isPlayTesting.value;
    _events.clear();
    _unrecorded.clear();
    if (playing && !_playing) _recordings.clear();
    if (!playing) _recording.clear();
    _playing = playing;
    update();
  }

  @override
  AnimatorRecording? recordingOf(Object instance) => _recordings[instance];

  @override
  bool isRecording(Object instance) => _recording.containsKey(instance);

  @override
  void record(AnimatorLiveInstance instance, {required bool on}) {
    if (on) {
      _recordings[instance.id] ??= AnimatorRecording();
      _recording[instance.id] = instance.animator;
    } else {
      _recording.remove(instance.id);
      _unrecorded.remove(instance.id);
    }
  }

  /// [path] changed on disk: an override set is read again when next
  /// asked about.
  void assetChanged(String path) => _graphOfSet.remove(path);

  /// Whether [animator] runs the graph at [graphPath].
  bool _runs(jge.AnimatorComponent animator, String graphPath) {
    final named = animator.graphPath.trim();
    if (named == graphPath) return true;
    if (!jge.AnimatorOverrideSet.isOverrideSet(named)) return false;
    return _graphOf(named) == graphPath;
  }

  /// The graph the override set at [path] borrows; null when it can't be
  /// read. Read once, until it changes ([assetChanged]).
  String? _graphOf(String path) => _graphOfSet.putIfAbsent(path, () {
    try {
      final text = PackageAssetPaths.of(
        scope.projectRoot,
      ).file(path).readAsStringSync();
      final json = jsonDecode(text);
      if (json is! Map<String, dynamic>) return null;
      return jge.AnimatorOverrideSet.fromJson(json).graphPath.trim();
    } catch (_) {
      return null;
    }
  });

  @override
  List<AnimatorLiveInstance> instancesOf(String graphPath) {
    if (!scope.isPlayTesting.value) return const [];
    final selected = scope.sceneState.selectedEntity.value;
    final out = <AnimatorLiveInstance>[];
    for (final e in scope.world.query([jge.AnimatorComponent])) {
      final animator = e.getComponent<jge.AnimatorComponent>();
      if (animator == null ||
          animator.output == null ||
          !_runs(animator, graphPath)) {
        continue;
      }
      final live = AnimatorLiveInstance(
        id: e.id,
        label: e.name ?? 'Entity ${e.id}',
        animator: animator,
      );
      identical(e, selected) ? out.insert(0, live) : out.add(live);
    }
    return out;
  }

  @override
  List<AnimatorLiveEvent> eventsOf(Object instance) =>
      _events[instance] ?? const [];

  /// Stops listening.
  void dispose() {
    _listening?.cancel();
    _listening = null;
    _heard = null;
  }
}
