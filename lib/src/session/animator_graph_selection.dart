import 'package:just_game_engine/just_game_engine.dart';

/// What the Animator has selected in the machine it shows: a node (a
/// state, a sub-machine, a conduit or an alias) by its name, a transition
/// by the nodes it joins, an entry transition or a comment by its index.
class AnimatorGraphSelection {
  /// The node called [name]: a state, sub-machine, conduit or alias.
  const AnimatorGraphSelection.state(String name)
    : state = name,
      from = null,
      to = null,
      entry = null,
      comment = null,
      nth = 0;

  /// The transition from [from] to [to]: the first between them, or with
  /// [nth] the one after that many others.
  const AnimatorGraphSelection.transition(
    String this.from,
    String this.to, {
    this.nth = 0,
  }) : state = null,
       entry = null,
       comment = null;

  /// [transition].
  AnimatorGraphSelection.of(AnimatorTransition transition)
    : this.transition(
        transition.from,
        transition.toExit ? exitNode : transition.to,
      );

  /// The entry transition at [index].
  const AnimatorGraphSelection.entryTransition(int index)
    : entry = index,
      state = null,
      from = null,
      to = null,
      comment = null,
      nth = 0;

  /// The comment at [index].
  const AnimatorGraphSelection.comment(int index)
    : comment = index,
      state = null,
      from = null,
      to = null,
      entry = null,
      nth = 0;

  /// The transition at [index] of [machine], told from others between the
  /// same nodes.
  static AnimatorGraphSelection ofIndex(AnimatorMachine machine, int index) {
    final t = machine.transitions[index];
    final to = t.toExit ? exitNode : t.to;
    var nth = 0;
    for (var i = 0; i < index; i++) {
      final o = machine.transitions[i];
      if (o.from == t.from && (o.toExit ? exitNode : o.to) == to) nth++;
    }
    return AnimatorGraphSelection.transition(t.from, to, nth: nth);
  }

  /// What a transition to the machine's Exit is selected as going [to].
  static const String exitNode = '\u0000exit';

  /// The node's name, for a node.
  final String? state;

  /// The node a transition leaves (or `*` for Any State).
  final String? from;

  /// The node a transition enters, or [exitNode].
  final String? to;

  /// The entry transition's index.
  final int? entry;

  /// The comment's index.
  final int? comment;

  /// For a transition: how many others between the same nodes come before
  /// it.
  final int nth;

  /// Whether it is a transition.
  bool get isTransition => from != null;

  /// Whether it is a node.
  bool get isNode => state != null;

  /// The index of the transition in [graph]'s base layer, or null.
  int? transitionIn(AnimatorGraph graph) => transitionInMachine(graph.base);

  /// The index of the transition in [machine], or null.
  int? transitionInMachine(AnimatorMachine machine) {
    if (!isTransition) return null;
    final exit = to == exitNode;
    var left = nth;
    for (var i = 0; i < machine.transitions.length; i++) {
      final t = machine.transitions[i];
      if (t.from == from && (exit ? t.toExit : !t.toExit && t.to == to)) {
        if (left == 0) return i;
        left--;
      }
    }
    return null;
  }

  /// Whether what it names is still in [graph]'s base layer.
  bool isIn(AnimatorGraph graph) => isInMachine(graph.base);

  /// Whether what it names is still in [machine].
  bool isInMachine(AnimatorMachine machine) {
    if (isTransition) return transitionInMachine(machine) != null;
    if (state != null) return machine.kindOf(state!) != null;
    if (entry != null) return entry! < machine.entryTransitions.length;
    return comment! < machine.comments.length;
  }

  @override
  bool operator ==(Object other) =>
      other is AnimatorGraphSelection &&
      other.state == state &&
      other.from == from &&
      other.to == to &&
      other.entry == entry &&
      other.comment == comment &&
      other.nth == nth;

  @override
  int get hashCode => Object.hash(state, from, to, entry, comment, nth);

  @override
  String toString() => isTransition
      ? 'transition($from → $to)'
      : state != null
      ? 'node($state)'
      : entry != null
      ? 'entry($entry)'
      : 'comment($comment)';
}

/// Where in a graph the Animator is: a layer, and a machine in it by its
/// path (empty for the layer's own).
class AnimatorFocus {
  /// The machine at [machine] in the layer at [layer].
  const AnimatorFocus({this.layer = 0, this.machine = ''});

  /// The layer's index in the graph's `allLayers` (0 is the base).
  final int layer;

  /// The machine's path from the layer's own; empty for that one.
  final String machine;

  /// The machines on the way, outermost first.
  List<String> get path =>
      machine.isEmpty ? const [] : machine.split(AnimatorMachine.separator);

  /// The machine [name] inside this one.
  AnimatorFocus into(String name) => AnimatorFocus(
    layer: layer,
    machine: machine.isEmpty
        ? name
        : '$machine${AnimatorMachine.separator}$name',
  );

  /// The machine [depth] machines in (0 is the layer's own).
  AnimatorFocus upTo(int depth) => AnimatorFocus(
    layer: layer,
    machine: path.take(depth).join(AnimatorMachine.separator),
  );

  @override
  bool operator ==(Object other) =>
      other is AnimatorFocus &&
      other.layer == layer &&
      other.machine == machine;

  @override
  int get hashCode => Object.hash(layer, machine);
}
