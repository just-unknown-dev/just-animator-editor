import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../session/session.dart';
import 'animator_model_stage.dart';
import 'animator_parameter_controls.dart';
import 'animator_simulation.dart';
import 'animator_skeleton_2d_stage.dart';
import 'animator_sprite_stage.dart';

/// The Animator's preview: [simulation] run by hand — play, pause, a step,
/// from the start — its parameters set by sliders, switches and buttons,
/// and the graph played on its atlas or 3-D model, as the game would play
/// it.
class AnimatorPreviewPane extends StatefulWidget {
  /// The preview of [simulation], of [session]'s graph.
  const AnimatorPreviewPane({
    super.key,
    required this.session,
    required this.simulation,
  });

  /// What is previewed.
  final AnimatorGraphSession session;

  /// The graph run without the game.
  final AnimatorSimulation simulation;

  @override
  State<AnimatorPreviewPane> createState() => _AnimatorPreviewPaneState();
}

class _AnimatorPreviewPaneState extends State<AnimatorPreviewPane>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _last = Duration.zero;

  AnimatorSimulation get _sim => widget.simulation;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      final dt = (elapsed - _last).inMicroseconds / 1e6;
      _last = elapsed;
      _sim.advance(dt);
    });
    _sim.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    if (_sim.playing && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!_sim.playing && _ticker.isActive) {
      _ticker.stop();
    }
    setState(() {});
  }

  @override
  void dispose() {
    _sim.removeListener(_changed);
    _ticker.dispose();
    super.dispose();
  }

  /// The speeds the pane offers.
  static const List<double> speeds = [0.1, 0.25, 0.5, 1, 2];

  static String _speedLabel(double speed) =>
      '${speed == speed.roundToDouble() ? speed.round() : speed}×';

  bool get _model {
    final source = widget.session.graph.value.atlasPath.toLowerCase();
    return source.endsWith('.glb') || source.endsWith('.gltf');
  }

  bool get _skeleton2D =>
      Skeleton2DFile.isSkeleton(widget.session.graph.value.atlasPath.trim());

  @override
  Widget build(BuildContext context) {
    final out = _sim.output;
    return ColoredBox(
      color: EditorTheme.surfaceDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _transport(out),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 320,
                  child: AnimatorParameterControls(
                    graph: widget.session.graph.value,
                    values: _sim.parameters,
                    onSet: _sim.set,
                    onFire: _sim.fire,
                  ),
                ),
                VerticalDivider(width: 1, color: EditorTheme.border),
                Expanded(
                  // The backdrop every preview window has.
                  child: ColoredBox(
                    color: PreviewLook.backdrop,
                    child: _model
                        ? AnimatorModelStage(
                            session: widget.session,
                            simulation: _sim,
                          )
                        : _skeleton2D
                        ? AnimatorSkeleton2DStage(
                            session: widget.session,
                            simulation: _sim,
                          )
                        : AnimatorSpriteStage(
                            session: widget.session,
                            simulation: _sim,
                          ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _transport(AnimatorOutput? out) => Container(
    height: 30,
    padding: const EdgeInsets.symmetric(horizontal: 6),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: EditorTheme.border)),
    ),
    child: Row(
      children: [
        Text(
          'SIMULATE',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: EditorTheme.textMuted,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(width: 8),
        EditorIconButton(
          icon: _sim.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          tooltip: _sim.playing ? 'Pause' : 'Play the graph',
          onTap: () => _sim.setPlaying(!_sim.playing),
        ),
        EditorIconButton(
          icon: Icons.skip_next_rounded,
          tooltip: 'One step (1/60 s)',
          onTap: _sim.stepOnce,
        ),
        EditorIconButton(
          icon: Icons.replay_rounded,
          tooltip: 'From the entry again',
          onTap: _sim.restart,
        ),
        const SizedBox(width: 6),
        PopupMenuButton<double>(
          tooltip: 'How fast it plays',
          initialValue: _sim.speed,
          color: EditorTheme.panelRaised,
          onSelected: (speed) => setState(() => _sim.speed = speed),
          itemBuilder: (context) => [
            for (final speed in speeds)
              PopupMenuItem(
                value: speed,
                height: 28,
                child: Text(
                  _speedLabel(speed),
                  style: TextStyle(
                    fontSize: 11,
                    color: EditorTheme.textPrimary,
                  ),
                ),
              ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              _speedLabel(_sim.speed),
              style: TextStyle(fontSize: 11, color: EditorTheme.textPrimary),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            [
              '${_sim.time.toStringAsFixed(2)} s',
              if (out != null)
                for (final l in out.layers)
                  '${l.name}: ${l.path.isEmpty ? '—' : l.path}'
                      '${l.transitionProgress != null ? ' (from ${l.transitionFrom})' : ''}',
            ].join('   ·   '),
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: EditorTheme.textSecondary),
          ),
        ),
      ],
    ),
  );
}
