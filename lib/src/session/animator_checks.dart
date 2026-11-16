import 'package:just_game_engine/just_game_engine.dart';

import 'animator_graph_selection.dart';

/// Something wrong with a graph, or worth a second look, and where it is.
class AnimatorProblem {
  /// [message], about [node] (when given) of the machine [at].
  const AnimatorProblem(
    this.message, {
    this.at,
    this.node,
    this.serious = true,
  });

  /// What is wrong, in words an author can act on.
  final String message;

  /// The machine it is in; null for the graph as a whole.
  final AnimatorFocus? at;

  /// The node it is about, in [at]; null for none.
  final String? node;

  /// Whether it is wrong (the graph won't play as meant), not only worth a
  /// look.
  final bool serious;
}

/// The Animator's checks over a graph: what `validate` finds, and more an
/// editor can say — states nothing enters, parameters nothing reads, a
/// binding of another kind, a driver its binding writes over, conduits
/// that lead round in a loop, states that play once and have no way out.
abstract final class AnimatorChecks {
  /// What is wrong with [graph]; [bindings] says what kind each binding
  /// reads, [behaviours] which behaviours there are.
  ///
  /// [maskFiles], when given, are the bone mask files the project has: a
  /// layer naming another is masked by nothing.
  static List<AnimatorProblem> of(
    AnimatorGraph graph, {
    AnimatorBindings? bindings,
    AnimatorBehaviours? behaviours,
    List<String>? maskFiles,
  }) {
    final out = [for (final p in graph.validate()) AnimatorProblem(p)];
    final layers = graph.allLayers;
    for (var i = 0; i < layers.length; i++) {
      final asset = layers[i].mask.asset;
      if (asset.isNotEmpty && maskFiles != null && !maskFiles.contains(asset)) {
        out.add(
          AnimatorProblem(
            'Layer "${layers[i].name}" plays through $asset, which is not '
            'in the project: it shows nothing.',
            at: AnimatorFocus(layer: i),
          ),
        );
      }
      if (layers[i].slot) {
        if (layers[i].machine.allStates.isNotEmpty) {
          out.add(
            AnimatorProblem(
              'Layer "${layers[i].name}" is a slot: its states never play, '
              'only the actions game code starts on it.',
              at: AnimatorFocus(layer: i),
              serious: false,
            ),
          );
        }
        continue;
      }
      _machine(out, layers[i].machine, AnimatorFocus(layer: i), graph);
      if (behaviours == null) continue;
      for (final (:path, :state) in layers[i].machine.allStates) {
        for (final b in state.behaviours) {
          if (b.id.trim().isEmpty || behaviours.of(b.id) != null) continue;
          final cut = path.lastIndexOf(AnimatorMachine.separator);
          out.add(
            AnimatorProblem(
              'State "$path" runs "${b.id}", which this game does not '
              'register: it runs nothing for it.',
              at: AnimatorFocus(
                layer: i,
                machine: cut < 0 ? '' : path.substring(0, cut),
              ),
              node: state.name,
              serious: false,
            ),
          );
        }
      }
    }
    final used = graph.usedParameters;
    for (final p in graph.parameters) {
      if (!used.contains(p.name)) {
        out.add(
          AnimatorProblem(
            'Parameter "${p.name}" is not read by anything.',
            serious: false,
          ),
        );
      }
      final binding = p.binding;
      final kind = binding == null ? null : bindings?.typeOf(binding);
      if (kind != null && _isNumber(kind) != _isNumber(p.type)) {
        out.add(
          AnimatorProblem(
            'Parameter "${p.name}" is a ${p.type.name} bound to "$binding", '
            'which reads a ${kind.name}.',
          ),
        );
      }
    }
    return out;
  }

  static bool _isNumber(AnimatorParameterType t) =>
      t == AnimatorParameterType.float || t == AnimatorParameterType.int;

  static String _head(String ref) {
    final cut = ref.indexOf(AnimatorMachine.separator);
    return cut < 0 ? ref : ref.substring(0, cut);
  }

  static void _machine(
    List<AnimatorProblem> out,
    AnimatorMachine m,
    AnimatorFocus at,
    AnimatorGraph graph,
  ) {
    // What can be entered: the entry, entry transitions' and transitions'
    // ends.
    final entered = <String>{
      if (m.entryName.isNotEmpty) _head(m.entryName),
      for (final t in m.entryTransitions) _head(t.to),
      for (final t in m.transitions)
        if (!t.toExit) _head(t.to),
    };
    for (final s in m.states) {
      if (!entered.contains(s.name)) {
        out.add(
          AnimatorProblem(
            'Nothing leads to "${s.name}": it is never entered.',
            at: at,
            node: s.name,
            serious: false,
          ),
        );
      }
      final leaves =
          m.transitionsFrom(s.name).isNotEmpty ||
          m.anyTransitions.isNotEmpty ||
          m.aliasesCovering(s.name).isNotEmpty;
      if (s.loop == false && !leaves) {
        out.add(
          AnimatorProblem(
            '"${s.name}" plays once and has no way out: it holds its last '
            'frame.',
            at: at,
            node: s.name,
            serious: false,
          ),
        );
      }
      for (final d in s.drivers) {
        if (graph.parameterNamed(d.parameter)?.binding != null) {
          out.add(
            AnimatorProblem(
              '"${s.name}" drives "${d.parameter}", which its binding '
              'writes over every frame.',
              at: at,
              node: s.name,
            ),
          );
        }
      }
    }
    for (final sub in m.machines) {
      if (!entered.contains(sub.name)) {
        out.add(
          AnimatorProblem(
            'Nothing leads to "${sub.name}": it is never entered.',
            at: at,
            node: sub.name,
            serious: false,
          ),
        );
      }
      _machine(out, sub, at.into(sub.name), graph);
    }
    // Conduits leading into each other round a loop pass through for ever.
    final next = {
      for (final c in m.conduits)
        c.name: {
          for (final t in m.transitionsFrom(c.name))
            if (!t.toExit && m.conduitNamed(_head(t.to)) != null) _head(t.to),
        },
    };
    final reported = <String>{};
    for (final start in next.keys) {
      final seen = <String>{};
      void walk(String c) {
        if (!seen.add(c)) return;
        for (final n in next[c] ?? const <String>{}) {
          if (n == start && reported.add(start)) {
            out.add(
              AnimatorProblem(
                'Conduit "$start" leads round a loop of conduits back to '
                'itself.',
                at: at,
                node: start,
              ),
            );
          }
          walk(n);
        }
      }

      walk(start);
    }
  }
}
