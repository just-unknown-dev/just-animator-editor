import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:meta/meta.dart' show internal;

import '../preview/animator_parameter_controls.dart';
import 'animator_fields.dart';
import 'animator_live.dart';
import 'animator_recording.dart';
import 'animator_rewind_strip.dart';

/// A running game's animator, under the graph while the game plays: its
/// parameters — set here as game code would set them, for this run only —
/// what each layer is doing, the events it lately sent, and, recorded,
/// its last seconds to scrub through (the rewind debugger). Once the game
/// stops, what was recorded is still here to scrub.
@internal
class AnimatorLivePane extends StatelessWidget {
  const AnimatorLivePane({
    super.key,
    required this.graph,
    this.instance,
    this.label = '',
    this.events = const [],
    this.now = 0,
    this.recording,
    this.recordingOn = false,
    this.onRecord,
    this.scrubAt,
    this.onScrub,
  });

  /// The graph it runs.
  final AnimatorGraph graph;

  /// Which animator; null once the game has stopped.
  final AnimatorLiveInstance? instance;

  /// What it is called, when [instance] is gone.
  final String label;

  /// What it sent lately, oldest first.
  final List<AnimatorLiveEvent> events;

  /// Seconds now, on the events' clock.
  final double now;

  /// What was recorded of it; null when nothing was.
  final AnimatorRecording? recording;

  /// Whether it is being recorded.
  final bool recordingOn;

  /// Starts or stops the recording; null when it can't be (the game has
  /// stopped).
  final ValueChanged<bool>? onRecord;

  /// The time scrubbed to; null while following the game.
  final double? scrubAt;

  /// Scrubs to a time; null goes back to following the game.
  final ValueChanged<double?>? onScrub;

  /// How long an event stays listed, seconds.
  static const double eventsFor = 4;

  /// The frame scrubbed to; null while following the game.
  AnimatorFrame? get frame {
    final at = scrubAt;
    return at == null ? null : recording?.frameAt(at);
  }

  @override
  Widget build(BuildContext context) {
    final live = instance;
    final rec = recording;
    final shown = frame;
    return ColoredBox(
      color: EditorTheme.surfaceDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(live),
          if (live != null)
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 320,
                    child: AnimatorParameterControls(
                      graph: graph,
                      values: shown?.parameters ?? live.animator.parameters,
                      onSet: shown != null
                          ? (_, _) {}
                          : (name, value) =>
                                live.animator.parameters[name] = value,
                      onFire: shown != null ? (_) {} : live.animator.setTrigger,
                      empty: 'No parameters.',
                    ),
                  ),
                  VerticalDivider(width: 1, color: EditorTheme.border),
                  Expanded(
                    child: shown != null
                        ? _frameLayers(shown)
                        : _layers(live.animator.output),
                  ),
                  VerticalDivider(width: 1, color: EditorTheme.border),
                  SizedBox(width: 230, child: _events()),
                ],
              ),
            )
          else if (shown != null)
            Expanded(child: _frameLayers(shown))
          else
            const Spacer(),
          if (rec != null && !rec.isEmpty) _rewind(rec, shown),
        ],
      ),
    );
  }

  Widget _header(AnimatorLiveInstance? live) => Container(
    height: 26,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: EditorTheme.border)),
    ),
    child: Row(
      children: [
        Text(
          live == null ? 'RECORDED' : 'LIVE',
          style: animatorLabelStyle.copyWith(
            fontWeight: FontWeight.w700,
            color: live == null
                ? EditorTheme.textSecondary
                : const Color(0xFF7DE6B1),
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            live == null
                ? '$label — the game has stopped; scrub what was recorded'
                : '${live.label} — values set here last for this run only; '
                      'a bound parameter is set again by its source',
            overflow: TextOverflow.ellipsis,
            style: animatorLabelStyle,
          ),
        ),
        if (onRecord case final record?)
          EditorIconButton(
            icon: recordingOn
                ? Icons.stop_circle_outlined
                : Icons.fiber_manual_record_outlined,
            color: recordingOn ? EditorTheme.error : null,
            tooltip: recordingOn
                ? 'Stop recording (what was recorded stays)'
                : 'Record it, to scrub back through (the rewind debugger)',
            onTap: () => record(!recordingOn),
          ),
        if (scrubAt != null && live != null)
          EditorIconButton(
            icon: Icons.fast_forward_rounded,
            tooltip: 'Back to the game, as it runs',
            onTap: () => onScrub?.call(null),
          ),
      ],
    ),
  );

  Widget _rewind(AnimatorRecording rec, AnimatorFrame? shown) {
    final end = rec.end!;
    final values = shown == null
        ? ''
        : [
            for (final p in graph.parameters)
              if (p.type != AnimatorParameterType.trigger)
                '${p.name} ${_value(shown.parameters[p.name])}',
          ].join('  ·  ');
    return Container(
      height: 104,
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: EditorTheme.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            shown == null
                ? 'REWIND — ${(end - rec.start!).toStringAsFixed(1)} s '
                      'recorded: tap or drag to look back'
                : 'REWIND — ${(shown.at - end).toStringAsFixed(2)} s'
                      '${values.isEmpty ? '' : '   ·   $values'}',
            overflow: TextOverflow.ellipsis,
            style: animatorLabelStyle,
          ),
          const SizedBox(height: 2),
          Expanded(
            child: AnimatorRewindStrip(
              recording: rec,
              graph: graph,
              scrubAt: scrubAt,
              onScrub: (t) => onScrub?.call(t),
            ),
          ),
        ],
      ),
    );
  }

  static String _value(Object? v) => switch (v) {
    final double d => d.toStringAsFixed(2),
    null => '—',
    _ => '$v',
  };

  Widget _layerRow(
    String name,
    double weight,
    String path,
    double? fade,
    String from,
    List<AnimatorBlendLeaf> leaves,
    List<String> tags,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        SizedBox(
          width: 90,
          child: Text(
            name,
            overflow: TextOverflow.ellipsis,
            style: animatorBodyStyle.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        SizedBox(
          width: 42,
          child: Text('${(weight * 100).round()}%', style: animatorLabelStyle),
        ),
        Expanded(
          child: Text(
            [
              path.isEmpty ? '—' : path,
              if (fade != null) 'from $from ${(fade * 100).round()}%',
              if (leaves.length > 1)
                [
                  for (final leaf in leaves)
                    if (leaf.weight > 0.01)
                      '${leaf.clip} ${(leaf.weight * 100).round()}%',
                ].join(' · '),
              if (tags.isNotEmpty) '#${tags.join(' #')}',
            ].join('   '),
            overflow: TextOverflow.ellipsis,
            style: animatorBodyStyle,
          ),
        ),
      ],
    ),
  );

  Widget _layers(AnimatorOutput? out) {
    if (out == null) {
      return Center(
        child: Text('Its graph is loading…', style: animatorLabelStyle),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        for (final l in out.layers)
          _layerRow(
            l.name,
            l.weight,
            l.path,
            l.transitionProgress,
            l.transitionFrom,
            l.isBlend ? l.leaves : const [],
            l.state?.tags ?? const [],
          ),
      ],
    );
  }

  Widget _frameLayers(AnimatorFrame f) => ListView(
    padding: const EdgeInsets.all(8),
    children: [
      for (final l in f.layers)
        _layerRow(
          l.index == 0
              ? AnimatorGraph.baseLayerName
              : (l.index - 1 < graph.layers.length
                    ? graph.layers[l.index - 1].name
                    : 'Layer ${l.index}'),
          l.weight,
          l.path,
          l.transitionProgress,
          l.transitionFrom,
          l.leaves,
          const [],
        ),
      if (f.events.isNotEmpty)
        Text('sent: ${f.events.join(', ')}', style: animatorLabelStyle),
    ],
  );

  Widget _events() {
    final recent = [
      for (final e in events.reversed)
        if (now - e.at <= eventsFor) e,
    ];
    if (recent.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(10),
        child: Text(
          'Events its states send show here as they are sent.',
          style: animatorLabelStyle,
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        for (final e in recent)
          Opacity(
            // Fresh ones bright, older ones fading.
            opacity: (1 - (now - e.at) / eventsFor).clamp(0.3, 1.0),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                children: [
                  Icon(
                    Icons.bolt_rounded,
                    size: 12,
                    color: now - e.at < 0.3
                        ? EditorTheme.warning
                        : EditorTheme.textMuted,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '${e.name}  ·  ${e.path}',
                      overflow: TextOverflow.ellipsis,
                      style: animatorBodyStyle,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
