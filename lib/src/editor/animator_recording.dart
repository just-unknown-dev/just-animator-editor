import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';

/// One moment of a running animator, as the rewind debugger keeps it:
/// every layer's state, progress, weight and crossfade, its blend's
/// shares, the parameters, and the events sent then.
@immutable
class AnimatorFrame {
  /// The animator at [at] seconds on its recording's clock.
  const AnimatorFrame({
    required this.at,
    required this.layers,
    required this.parameters,
    this.events = const [],
  });

  /// [output] and [parameters] as they are now — copied, as both change.
  factory AnimatorFrame.of(
    double at,
    AnimatorOutput output,
    Map<String, Object> parameters, {
    List<String> events = const [],
  }) => AnimatorFrame(
    at: at,
    layers: [
      for (final l in output.layers)
        AnimatorLayerSnapshot(
          index: l.index,
          path: l.path,
          progress: l.progress,
          weight: l.weight,
          transitionFrom: l.transitionFrom,
          transitionProgress: l.transitionProgress,
          leaves: List.unmodifiable(l.leaves),
        ),
    ],
    parameters: Map.unmodifiable(parameters),
    events: List.unmodifiable(events),
  );

  /// When, in seconds on the recording's clock.
  final double at;

  /// Every layer, the base first.
  final List<AnimatorLayerSnapshot> layers;

  /// The parameters' values.
  final Map<String, Object> parameters;

  /// The events sent since the frame before.
  final List<String> events;

  /// Whether [other] shows the same moment: every layer where it was —
  /// the game paused.
  bool sameAs(AnimatorFrame other) {
    if (other.layers.length != layers.length) return false;
    for (var i = 0; i < layers.length; i++) {
      final a = layers[i], b = other.layers[i];
      if (a.path != b.path ||
          a.progress != b.progress ||
          a.weight != b.weight ||
          a.transitionProgress != b.transitionProgress) {
        return false;
      }
    }
    return events.isEmpty;
  }
}

/// The last [capacity] frames of one animator, oldest first: what the
/// rewind debugger scrubs through. Recording never touches the game.
class AnimatorRecording {
  /// An empty recording keeping up to [capacity] frames.
  AnimatorRecording({this.capacity = 900})
    : _ring = List<AnimatorFrame?>.filled(capacity, null);

  /// How many frames it keeps: the oldest go as new ones come.
  final int capacity;

  final List<AnimatorFrame?> _ring;
  int _start = 0;
  int _length = 0;

  /// How many frames it holds.
  int get length => _length;

  /// Whether it holds none.
  bool get isEmpty => _length == 0;

  /// The frame [i] from the oldest.
  AnimatorFrame operator [](int i) {
    RangeError.checkValidIndex(i, this, 'index', _length);
    return _ring[(_start + i) % capacity]!;
  }

  /// The oldest frame's time; null when empty.
  double? get start => isEmpty ? null : this[0].at;

  /// The newest frame's time; null when empty.
  double? get end => isEmpty ? null : this[_length - 1].at;

  /// Adds [frame], the newest; one the same as the newest (the game
  /// paused) is not kept.
  void add(AnimatorFrame frame) {
    if (_length > 0 && frame.sameAs(this[_length - 1])) return;
    if (_length < capacity) {
      _ring[(_start + _length) % capacity] = frame;
      _length++;
    } else {
      _ring[_start] = frame;
      _start = (_start + 1) % capacity;
    }
  }

  /// The frame shown at [time]: the last at or before it (the oldest
  /// before the start); null when empty.
  AnimatorFrame? frameAt(double time) {
    if (isEmpty) return null;
    var lo = 0, hi = _length - 1;
    if (this[0].at >= time) return this[0];
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (this[mid].at <= time) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return this[lo];
  }

  /// Forgets every frame.
  void clear() {
    _ring.fillRange(0, capacity, null);
    _start = 0;
    _length = 0;
  }
}
