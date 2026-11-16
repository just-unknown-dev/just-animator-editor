import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:meta/meta.dart' show internal;

import 'animator_recording.dart';

/// A recording, end to end — Unreal's rewind debugger: a bar per layer,
/// split where its state changed and named, the number parameters as
/// curves under them, the events as ticks over them, and where it is
/// scrubbed to. A tap or a drag scrubs; [onScrub] hears the time.
@internal
class AnimatorRewindStrip extends StatelessWidget {
  const AnimatorRewindStrip({
    super.key,
    required this.recording,
    required this.graph,
    required this.onScrub,
    this.scrubAt,
  });

  /// What is shown.
  final AnimatorRecording recording;

  /// The graph recorded: which parameters are numbers, and in what order.
  final AnimatorGraph graph;

  /// Where it is scrubbed to; null while it follows the game.
  final double? scrubAt;

  /// Called with the time a tap or drag lands on.
  final ValueChanged<double> onScrub;

  /// The parameters drawn as curves, most four.
  List<String> get _curves => [
    for (final p in graph.parameters)
      if (p.type != AnimatorParameterType.trigger) p.name,
  ].take(4).toList();

  void _scrub(double dx, double width) {
    final start = recording.start, end = recording.end;
    if (start == null || end == null || width <= 0) return;
    onScrub(start + (dx / width).clamp(0.0, 1.0) * (end - start));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (d) => _scrub(d.localPosition.dx, box.maxWidth),
      onHorizontalDragUpdate: (d) => _scrub(d.localPosition.dx, box.maxWidth),
      child: CustomPaint(
        size: Size(box.maxWidth, box.maxHeight),
        painter: _StripPainter(recording, _curves, scrubAt),
      ),
    ),
  );
}

final class _StripPainter extends CustomPainter {
  _StripPainter(this.recording, this.curves, this.scrubAt)
    : _length = recording.length,
      _end = recording.end;

  final AnimatorRecording recording;
  final List<String> curves;
  final double? scrubAt;
  // What it showed, for [shouldRepaint]: a recording is one object, filled.
  final int _length;
  final double? _end;

  static const _curveColours = [
    Color(0xFF7DD8E0),
    Color(0xFFE6A23C),
    Color(0xFFB98CF0),
    Color(0xFF9BE07D),
  ];

  static Color _stateColour(String path) {
    if (path.isEmpty) return const Color(0xFF2A2E35);
    final h = path.hashCode % 360;
    return HSLColor.fromAHSL(1, h.toDouble(), 0.38, 0.38).toColor();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final n = recording.length;
    final start = recording.start, end = recording.end;
    if (n == 0 || start == null || end == null) return;
    final span = math.max(end - start, 1e-6);
    double x(double t) => (t - start) / span * size.width;
    final layers = recording[n - 1].layers.length;
    const row = 16.0, gap = 2.0, top = 10.0;
    final barsBottom = top + math.min(layers, 4) * (row + gap);

    void label(String text, Offset at, double maxWidth, Color colour) {
      if (maxWidth < 24) return;
      (TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(fontSize: 9, color: colour),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: maxWidth)).paint(canvas, at);
    }

    // A bar per layer: a run of the same state is one span.
    for (var l = 0; l < math.min(layers, 4); l++) {
      final y = top + l * (row + gap);
      var runStart = 0;
      for (var i = 1; i <= n; i++) {
        final ends =
            i == n ||
            l >= recording[i].layers.length ||
            recording[i].layers[l].path != recording[runStart].layers[l].path;
        if (!ends) continue;
        final path = l < recording[runStart].layers.length
            ? recording[runStart].layers[l].path
            : '';
        final left = x(recording[runStart].at);
        final right = i == n ? size.width : x(recording[i].at);
        canvas.drawRect(
          Rect.fromLTRB(left, y, math.max(left + 1, right), y + row),
          Paint()..color = _stateColour(path),
        );
        label(
          path.isEmpty ? '—' : path,
          Offset(left + 3, y + 2),
          right - left - 6,
          Colors.white,
        );
        runStart = i;
      }
    }

    // The number parameters, each scaled to its own range.
    final curveTop = barsBottom + 4, curveBottom = size.height - 2;
    if (curveBottom - curveTop > 8) {
      for (var c = 0; c < curves.length; c++) {
        final name = curves[c];
        var lo = double.infinity, hi = -double.infinity;
        for (var i = 0; i < n; i++) {
          final v = AnimatorParameter.asNumber(recording[i].parameters[name]);
          lo = math.min(lo, v);
          hi = math.max(hi, v);
        }
        final range = hi - lo;
        double y(double v) => range <= 1e-9
            ? curveBottom
            : curveBottom - (v - lo) / range * (curveBottom - curveTop);
        final path = Path();
        for (var i = 0; i < n; i++) {
          final f = recording[i];
          final p = Offset(
            x(f.at),
            y(AnimatorParameter.asNumber(f.parameters[name])),
          );
          i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
        }
        final colour = _curveColours[c % _curveColours.length];
        canvas.drawPath(
          path,
          Paint()
            ..color = colour
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
        label(name, Offset(4 + c * 70.0, curveTop), 66, colour);
      }
    }

    // Events, as ticks over the bars.
    final tick = Paint()
      ..color = EditorTheme.warning
      ..strokeWidth = 2;
    for (var i = 0; i < n; i++) {
      if (recording[i].events.isEmpty) continue;
      final ex = x(recording[i].at);
      canvas.drawLine(Offset(ex, 0), Offset(ex, top - 1), tick);
    }

    final at = scrubAt;
    if (at != null) {
      final sx = x(at.clamp(start, end));
      canvas.drawLine(
        Offset(sx, 0),
        Offset(sx, size.height),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_StripPainter old) =>
      !identical(old.recording, recording) ||
      old._length != _length ||
      old._end != _end ||
      old.scrubAt != scrubAt ||
      old.curves.join() != curves.join();
}
