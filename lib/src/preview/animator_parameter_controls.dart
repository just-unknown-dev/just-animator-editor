import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:meta/meta.dart' show internal;

/// A control for each of [graph]'s parameters, set to [values]: a slider
/// for a number (over the range the graph tests it against and blends it
/// by), a switch for a bool, a Fire button for a trigger. The Simulate
/// pane sets its simulation with them; the Live pane a running game's
/// animator.
@internal
class AnimatorParameterControls extends StatelessWidget {
  const AnimatorParameterControls({
    super.key,
    required this.graph,
    required this.values,
    required this.onSet,
    required this.onFire,
    this.empty =
        'No parameters: add some in the Parameters tab, and set them here '
        'to see the graph answer.',
  });

  /// Whose parameters.
  final AnimatorGraph graph;

  /// Their values now, by name.
  final Map<String, Object> values;

  /// Sets the parameter called by the name to the value.
  final void Function(String name, Object value) onSet;

  /// Sets the trigger called by the name.
  final void Function(String name) onFire;

  /// What is said when the graph has no parameters.
  final String empty;

  /// The range a number parameter's slider covers: what the graph tests it
  /// against and blends it by, and its value now, with room either side.
  static (double, double) rangeOf(
    AnimatorGraph graph,
    String name,
    double now,
  ) {
    var lo = math.min(0.0, now), hi = math.max(1.0, now);
    void see(num v) {
      lo = math.min(lo, v.toDouble());
      hi = math.max(hi, v.toDouble());
    }

    void inTree(AnimatorBlendTree tree) {
      for (final mo in tree.motions) {
        if (tree.parameter == name) see(tree.isTwoD ? mo.x : mo.threshold);
        if (tree.parameterY == name) see(mo.y);
        final nested = mo.tree;
        if (nested != null) inTree(nested);
      }
    }

    void inMachine(AnimatorMachine m) {
      for (final t in m.transitions) {
        for (final c in t.conditions) {
          if (c.parameter == name && c.value is num) see(c.value as num);
        }
      }
      for (final s in m.states) {
        final tree = s.blend;
        if (tree != null) inTree(tree);
      }
      m.machines.forEach(inMachine);
    }

    for (final l in graph.allLayers) {
      inMachine(l.machine);
    }
    final pad = (hi - lo) * 0.25;
    return (lo < 0 ? lo - pad : lo, hi + pad);
  }

  @override
  Widget build(BuildContext context) {
    final params = graph.parameters;
    if (params.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(10),
        child: Text(
          empty,
          style: TextStyle(fontSize: 11, color: EditorTheme.textMuted),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [for (final p in params) _parameter(p)],
    );
  }

  Widget _parameter(AnimatorParameter p) {
    final value = values[p.name];
    final label = SizedBox(
      width: 92,
      child: Text(
        p.name,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, color: EditorTheme.textPrimary),
      ),
    );
    final Widget control = switch (p.type) {
      AnimatorParameterType.bool => Align(
        alignment: Alignment.centerLeft,
        child: EditorToggle(
          value: AnimatorParameter.asBool(value),
          label: p.name,
          onChanged: (v) => onSet(p.name, v),
        ),
      ),
      AnimatorParameterType.trigger => Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          onPressed: () => onFire(p.name),
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            foregroundColor: value == true ? EditorTheme.success : null,
          ),
          child: Text(value == true ? 'set' : 'Fire'),
        ),
      ),
      _ => () {
        final now = AnimatorParameter.asNumber(value);
        final (lo, hi) = rangeOf(graph, p.name, now);
        final whole = p.type == AnimatorParameterType.int;
        void set(double v) => onSet(p.name, whole ? v.round() : v);
        return EditorSlider(
          min: lo,
          max: hi,
          value: now.clamp(lo, hi),
          step: whole ? 1 : 0,
          decimals: whole ? 0 : 2,
          onChanged: set,
          onChangeEnd: set,
        );
      }(),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          label,
          Expanded(child: control),
          const SizedBox(width: 4),
          if (p.binding != null)
            Tooltip(
              message: 'In the game, "${p.binding}" fills it in',
              child: Icon(Icons.link, size: 12, color: EditorTheme.textMuted),
            ),
        ],
      ),
    );
  }
}
