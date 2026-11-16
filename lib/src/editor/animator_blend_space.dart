import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:meta/meta.dart' show internal;

import 'animator_fields.dart';

/// A blend tree's space, as Unity and Unreal draw it: a line (one
/// parameter) or a plane (two) with each motion at its place, and a preview
/// point to drag — each motion's weight there drawn round it. Drag a
/// motion to move it (one step, made when let go). A direct tree is a
/// slider a motion.
@internal
class AnimatorBlendSpace extends StatefulWidget {
  const AnimatorBlendSpace({
    super.key,
    required this.tree,
    required this.onChanged,
    this.onPreview,
  });

  /// The tree shown.
  final AnimatorBlendTree tree;

  /// The tree, with a motion moved.
  final ValueChanged<AnimatorBlendTree> onChanged;

  /// The preview's parameter values, as the point is dragged.
  final void Function(Map<String, double> values)? onPreview;

  /// How tall the plane is (a line is shorter).
  static const double height = 170;

  @override
  State<AnimatorBlendSpace> createState() => _AnimatorBlendSpaceState();
}

class _AnimatorBlendSpaceState extends State<AnimatorBlendSpace> {
  Offset _preview = Offset.zero; // in the tree's units
  bool _previewSet = false;
  int? _dragging; // a motion; -1 for the preview
  AnimatorBlendTree? _draft;
  final Map<String, double> _direct = {};

  AnimatorBlendTree get _tree => _draft ?? widget.tree;

  /// The rectangle of the tree's units shown: its motions, with a margin.
  Rect _bounds(AnimatorBlendTree t) {
    if (t.motions.isEmpty) return const Rect.fromLTRB(-1, -1, 1, 1);
    var left = double.infinity, right = -double.infinity;
    var top = double.infinity, bottom = -double.infinity;
    for (final m in t.motions) {
      final x = t.isTwoD ? m.x : m.threshold;
      final y = t.isTwoD ? m.y : 0.0;
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
    }
    final w = math.max(right - left, 1.0), h = math.max(bottom - top, 1.0);
    return Rect.fromLTRB(
      left - w * 0.15,
      top - h * 0.15,
      right + w * 0.15,
      bottom + h * 0.15,
    );
  }

  Offset _toView(Offset unit, Rect b, Size size) => Offset(
    (unit.dx - b.left) / b.width * size.width,
    // y up.
    (1 - (unit.dy - b.top) / b.height) * size.height,
  );

  Offset _toUnit(Offset view, Rect b, Size size) => Offset(
    b.left + view.dx / size.width * b.width,
    b.top + (1 - view.dy / size.height) * b.height,
  );

  Offset _motionAt(AnimatorBlendTree t, AnimatorBlendMotion m) =>
      t.isTwoD ? Offset(m.x, m.y) : Offset(m.threshold, 0);

  List<double> _weights(AnimatorBlendTree t) => t.weightsOf(
    (p) => p == t.parameter
        ? _preview.dx
        : p == t.parameterY
        ? _preview.dy
        : _direct[p] ?? 0,
  );

  @override
  Widget build(BuildContext context) {
    final t = _tree;
    if (t.mode == AnimatorBlendMode.direct) return _directSliders(t);
    final height = t.isTwoD ? AnimatorBlendSpace.height : 64.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, height);
        final b = _bounds(widget.tree);
        if (!_previewSet) {
          _preview = t.motions.isEmpty
              ? Offset.zero
              : _motionAt(t, t.motions.first);
          _previewSet = true;
        }
        final weights = _weights(t);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              onPanStart: (d) {
                final p = d.localPosition;
                _dragging = -1;
                for (var i = 0; i < t.motions.length; i++) {
                  final at = _toView(_motionAt(t, t.motions[i]), b, size);
                  if ((at - p).distance < 9) _dragging = i;
                }
                if (_dragging == -1) _movePreview(p, b, size, t);
              },
              onPanUpdate: (d) {
                final i = _dragging;
                if (i == null) return;
                if (i < 0) return _movePreview(d.localPosition, b, size, t);
                final u = _toUnit(d.localPosition, b, size);
                final m = t.motions[i];
                double round(double v) => (v * 100).round() / 100;
                setState(() {
                  _draft = t.copyWith(
                    motions: [
                      for (var k = 0; k < t.motions.length; k++)
                        k != i
                            ? t.motions[k]
                            : t.isTwoD
                            ? m.copyWith(x: round(u.dx), y: round(u.dy))
                            : m.copyWith(threshold: round(u.dx)),
                    ],
                  );
                });
              },
              onPanEnd: (_) {
                final next = _draft;
                _dragging = null;
                if (next != null) widget.onChanged(next);
                setState(() => _draft = null);
              },
              child: CustomPaint(
                size: size,
                painter: _SpacePainter(
                  tree: t,
                  bounds: b,
                  preview: _preview,
                  weights: weights,
                  toView: (u) => _toView(u, b, size),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                [
                  if (t.isTwoD)
                    '${t.parameter} ${_preview.dx.toStringAsFixed(2)}, '
                        '${t.parameterY} ${_preview.dy.toStringAsFixed(2)}'
                  else
                    '${t.parameter} ${_preview.dx.toStringAsFixed(2)}',
                  'drag the dot to preview, a motion to move it',
                ].join('  ·  '),
                style: animatorLabelStyle,
              ),
            ),
          ],
        );
      },
    );
  }

  void _movePreview(Offset view, Rect b, Size size, AnimatorBlendTree t) {
    final u = _toUnit(view, b, size);
    setState(() => _preview = t.isTwoD ? u : Offset(u.dx, 0));
    widget.onPreview?.call({
      t.parameter: _preview.dx,
      if (t.isTwoD) t.parameterY: _preview.dy,
    });
  }

  Widget _directSliders(AnimatorBlendTree t) {
    final weights = _weights(t);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < t.motions.length; i++)
          Row(
            children: [
              SizedBox(
                width: 90,
                child: Text(
                  t.motions[i].parameter.isEmpty
                      ? '(no parameter)'
                      : t.motions[i].parameter,
                  style: animatorLabelStyle,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Expanded(
                child: Slider(
                  value: (_direct[t.motions[i].parameter] ?? 0).clamp(0.0, 1.0),
                  onChanged: t.motions[i].parameter.isEmpty
                      ? null
                      : (v) {
                          setState(() => _direct[t.motions[i].parameter] = v);
                          widget.onPreview?.call(Map.of(_direct));
                        },
                ),
              ),
              SizedBox(
                width: 36,
                child: Text(
                  '${(weights[i] * 100).round()}%',
                  style: animatorLabelStyle,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

final class _SpacePainter extends CustomPainter {
  _SpacePainter({
    required this.tree,
    required this.bounds,
    required this.preview,
    required this.weights,
    required this.toView,
  });

  final AnimatorBlendTree tree;
  final Rect bounds;
  final Offset preview;
  final List<double> weights;
  final Offset Function(Offset unit) toView;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(4)),
      Paint()..color = EditorTheme.surfaceDarkest,
    );
    final axis = Paint()
      ..color = EditorTheme.border
      ..strokeWidth = 1;
    final origin = toView(Offset.zero);
    if (tree.isTwoD) {
      canvas
        ..drawLine(Offset(0, origin.dy), Offset(size.width, origin.dy), axis)
        ..drawLine(Offset(origin.dx, 0), Offset(origin.dx, size.height), axis);
    } else {
      final y = size.height / 2;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), axis);
      // Each motion's share, a triangle peaking at its place.
      final order = List<int>.generate(tree.motions.length, (i) => i)
        ..sort(
          (a, b) =>
              tree.motions[a].threshold.compareTo(tree.motions[b].threshold),
        );
      for (var k = 0; k < order.length; k++) {
        final at = toView(Offset(tree.motions[order[k]].threshold, 0)).dx;
        final left = k == 0
            ? 0.0
            : toView(Offset(tree.motions[order[k - 1]].threshold, 0)).dx;
        final right = k == order.length - 1
            ? size.width
            : toView(Offset(tree.motions[order[k + 1]].threshold, 0)).dx;
        final path = Path()
          ..moveTo(left, size.height - 4)
          ..lineTo(at, 6)
          ..lineTo(right, size.height - 4)
          ..close();
        canvas.drawPath(
          path,
          Paint()..color = EditorTheme.accent.withValues(alpha: 0.10),
        );
      }
    }
    for (var i = 0; i < tree.motions.length; i++) {
      final m = tree.motions[i];
      final at = toView(tree.isTwoD ? Offset(m.x, m.y) : Offset(m.threshold, 0))
          .translate(
            0,
            tree.isTwoD ? 0 : size.height / 2 - toView(Offset.zero).dy,
          );
      final w = i < weights.length ? weights[i] : 0.0;
      if (w > 0.001) {
        canvas.drawCircle(
          at,
          6 + 18 * math.sqrt(w),
          Paint()..color = EditorTheme.success.withValues(alpha: 0.25),
        );
      }
      canvas.drawCircle(at, 5, Paint()..color = EditorTheme.textPrimary);
      final label = TextPainter(
        text: TextSpan(
          text: m.tree != null ? '⧉' : m.clip,
          style: TextStyle(fontSize: 9, color: EditorTheme.textSecondary),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, at + const Offset(7, -12));
    }
    final p = toView(
      preview,
    ).translate(0, tree.isTwoD ? 0 : size.height / 2 - toView(Offset.zero).dy);
    canvas.drawCircle(p, 6, Paint()..color = const Color(0xFFE26A6A));
    canvas.drawCircle(
      p,
      6,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_SpacePainter old) => true;
}
