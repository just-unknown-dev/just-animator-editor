import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:meta/meta.dart' show internal;

import 'animator_fields.dart';

/// A transition laid out in time, as Unity draws it: the clip being left
/// above, the one entered below, the crossfade where they overlap. Drag
/// the exit marker for the exit time, the end of the overlap for the
/// blend's length, the lower clip for where it starts (the offset). A drag
/// is one step, made when let go.
@internal
class AnimatorTransitionTimeline extends StatefulWidget {
  const AnimatorTransitionTimeline({
    super.key,
    required this.transition,
    required this.fromName,
    required this.toName,
    this.fromLength,
    this.toLength,
    required this.onChanged,
  });

  /// The transition shown.
  final AnimatorTransition transition;

  /// What the upper bar is called: the state left.
  final String fromName;

  /// What the lower bar is called: the state entered.
  final String toName;

  /// Seconds one pass of the state left takes; null when not known.
  final double? fromLength;

  /// Seconds one pass of the state entered takes; null when not known.
  final double? toLength;

  /// The transition, changed by a drag let go.
  final ValueChanged<AnimatorTransition> onChanged;

  /// How tall it is.
  static const double height = 84;

  @override
  State<AnimatorTransitionTimeline> createState() =>
      _AnimatorTransitionTimelineState();
}

enum _Grip { exit, blend, offset }

class _AnimatorTransitionTimelineState
    extends State<AnimatorTransitionTimeline> {
  AnimatorTransition? _draft;
  _Grip? _grip;
  double _grabX = 0;
  AnimatorTransition? _grabbed;

  AnimatorTransition get _t => _draft ?? widget.transition;

  double get _from => _known(widget.fromLength);
  double get _to => _known(widget.toLength);
  static double _known(double? s) => s == null || s <= 0 ? 1 : s;

  /// Where the old state is left, in seconds from its start.
  double _exitAt(AnimatorTransition t) =>
      (t.hasExitTime ? t.exitTime : 0.75) * _from;

  double _fadeSeconds(AnimatorTransition t) =>
      t.durationMode == AnimatorDurationMode.normalized
      ? t.duration * _from
      : t.duration;

  double _span(AnimatorTransition t) => math.max(
    _from * math.max(1.0, t.exitTime) * 1.1,
    _exitAt(t) + math.max(_fadeSeconds(t), _to * (1 - t.offset)) + _to * 0.1,
  );

  _Grip? _gripAt(Offset p, double perSecond) {
    final t = _t;
    final exitX = _exitAt(t) * perSecond;
    final fadeX = (_exitAt(t) + _fadeSeconds(t)) * perSecond;
    if ((p.dx - fadeX).abs() < 8 && p.dy > 22) return _Grip.blend;
    if ((p.dx - exitX).abs() < 8 && t.hasExitTime) return _Grip.exit;
    if (p.dy > 46) return _Grip.offset;
    return null;
  }

  void _drag(Offset p, double perSecond) {
    final grabbed = _grabbed!;
    final dx = (p.dx - _grabX) / perSecond; // seconds
    setState(() {
      switch (_grip!) {
        case _Grip.exit:
          final at = (_exitAt(grabbed) + dx) / _from;
          _draft = grabbed.copyWith(
            exitTime: (math.max(0.0, at) * 100).round() / 100,
          );
        case _Grip.blend:
          final seconds = math.max(0.0, _fadeSeconds(grabbed) + dx);
          final value = grabbed.durationMode == AnimatorDurationMode.normalized
              ? seconds / _from
              : seconds;
          _draft = grabbed.copyWith(duration: (value * 100).round() / 100);
        case _Grip.offset:
          // Pulling the lower clip left starts it further in.
          final at = (grabbed.offset - dx / _to).clamp(0.0, 1.0);
          _draft = grabbed.copyWith(offset: (at * 100).round() / 100);
      }
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final t = _t;
      final perSecond = width / _span(t);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.resizeLeftRight,
            child: GestureDetector(
              onHorizontalDragStart: (d) {
                final grip = _gripAt(d.localPosition, perSecond);
                if (grip == null) return;
                _grip = grip;
                _grabX = d.localPosition.dx;
                _grabbed = _t;
              },
              onHorizontalDragUpdate: (d) {
                if (_grip != null) _drag(d.localPosition, perSecond);
              },
              onHorizontalDragEnd: (_) {
                final next = _draft;
                _grip = null;
                _grabbed = null;
                if (next != null) widget.onChanged(next);
                setState(() => _draft = null);
              },
              child: CustomPaint(
                size: Size(width, AnimatorTransitionTimeline.height),
                painter: _TimelinePainter(
                  transition: t,
                  perSecond: perSecond,
                  fromLength: _from,
                  toLength: _to,
                  exitAt: _exitAt(t),
                  fadeSeconds: _fadeSeconds(t),
                  fromName: widget.fromName,
                  toName: widget.toName,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              [
                if (t.hasExitTime)
                  'leaves at ${(t.exitTime * 100).round()}%'
                else
                  'leaves when the conditions hold',
                'blends ${_fadeSeconds(t).toStringAsFixed(2)} s',
                if (t.offset > 0) 'starts ${(t.offset * 100).round()}% in',
                if (widget.fromLength == null || widget.toLength == null)
                  'clip lengths not known: 1 s each',
              ].join('  ·  '),
              style: animatorLabelStyle,
            ),
          ),
        ],
      );
    },
  );
}

final class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    required this.transition,
    required this.perSecond,
    required this.fromLength,
    required this.toLength,
    required this.exitAt,
    required this.fadeSeconds,
    required this.fromName,
    required this.toName,
  });

  final AnimatorTransition transition;
  final double perSecond;
  final double fromLength;
  final double toLength;
  final double exitAt;
  final double fadeSeconds;
  final String fromName;
  final String toName;

  @override
  void paint(Canvas canvas, Size size) {
    final back = Paint()..color = EditorTheme.surfaceDarkest;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(4)),
      back,
    );
    // Seconds ruler.
    final tick = Paint()
      ..color = EditorTheme.border
      ..strokeWidth = 1;
    final step = _niceStep(size.width / perSecond);
    for (var s = 0.0; s * perSecond < size.width; s += step) {
      final x = s * perSecond;
      canvas.drawLine(Offset(x, 0), Offset(x, 8), tick);
      _label(
        canvas,
        '${s.toStringAsFixed(step < 1 ? 1 : 0)}s',
        Offset(x + 2, 0),
      );
    }
    const top = 22.0, rowH = 22.0, bottom = 50.0;
    final from = Paint()..color = const Color(0xFF3D5A80);
    final to = Paint()..color = const Color(0xFF4A6E4D);
    // The state left: as far as it plays, a pass at a time.
    final fromEnd = exitAt + fadeSeconds;
    canvas.drawRect(Rect.fromLTWH(0, top, fromEnd * perSecond, rowH), from);
    for (var p = fromLength; p < fromEnd; p += fromLength) {
      canvas.drawLine(
        Offset(p * perSecond, top),
        Offset(p * perSecond, top + rowH),
        Paint()
          ..color = EditorTheme.textMuted
          ..strokeWidth = 1,
      );
    }
    _label(canvas, fromName, const Offset(4, top + 4), bright: true);
    // The state entered, from where it is left; its start pulled in by the
    // offset.
    final startX = exitAt * perSecond;
    final toWidth = toLength * (1 - transition.offset) * perSecond;
    canvas.drawRect(Rect.fromLTWH(startX, bottom, toWidth, rowH), to);
    _label(canvas, toName, Offset(startX + 4, bottom + 4), bright: true);
    // The crossfade.
    final fade = Rect.fromLTWH(
      startX,
      top,
      fadeSeconds * perSecond,
      bottom + rowH - top,
    );
    canvas.drawRect(
      fade,
      Paint()..color = EditorTheme.accent.withValues(alpha: 0.25),
    );
    final blendEnd = Paint()
      ..color = EditorTheme.accent
      ..strokeWidth = 2;
    canvas.drawLine(fade.topRight, fade.bottomRight, blendEnd);
    // Where it leaves.
    final exit = Paint()
      ..color = transition.hasExitTime
          ? const Color(0xFFF5D76E)
          : EditorTheme.textMuted
      ..strokeWidth = 2;
    canvas.drawLine(
      Offset(startX, top - 4),
      Offset(startX, bottom + rowH),
      exit,
    );
  }

  static double _niceStep(double seconds) {
    for (final s in const [0.1, 0.25, 0.5, 1.0, 2.0, 5.0, 10.0]) {
      if (seconds / s <= 8) return s;
    }
    return 30;
  }

  static void _label(
    Canvas canvas,
    String text,
    Offset at, {
    bool bright = false,
  }) {
    final p = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 9,
          color: bright ? EditorTheme.textPrimary : EditorTheme.textMuted,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    p.paint(canvas, at);
  }

  @override
  bool shouldRepaint(_TimelinePainter old) => true;
}
