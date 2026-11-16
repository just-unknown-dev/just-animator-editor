import 'dart:convert';
import 'dart:math' as math;

import 'package:just_game_engine/just_game_engine.dart';

import 'animator_graph_selection.dart';
import 'animator_graph_session.dart';

/// The canvas's Any State node, as a link's end: [AnimatorTransition.anyState].
const String anyStateNode = AnimatorTransition.anyState;

/// What the Animator does to the machine it shows beyond states and
/// transitions — sub-machines, conduits, aliases, comments, entry
/// transitions — to the graph's layers, and to what is selected: delete,
/// copy, paste, duplicate. Each call is one undo step.
extension AnimatorGraphEdits on AnimatorGraphSession {
  // ── Nodes ────────────────────────────────────────────────────────────────

  /// Adds a sub-machine at ([x], [y]) and selects it.
  String addMachine(double x, double y) {
    final name = uniqueName('Machine');
    editMachine(
      (m) => m.copyWith(
        machines: [
          ...m.machines,
          AnimatorMachine(name: name, x: x, y: y),
        ],
        entry: m.states.isEmpty && m.machines.isEmpty ? name : m.entry,
      ),
    );
    select(AnimatorGraphSelection.state(name));
    return name;
  }

  /// Adds a conduit at ([x], [y]) and selects it.
  String addConduit(double x, double y) {
    final name = uniqueName('conduit');
    editMachine(
      (m) => m.copyWith(
        conduits: [
          ...m.conduits,
          AnimatorConduit(name: name, x: x, y: y),
        ],
      ),
    );
    select(AnimatorGraphSelection.state(name));
    return name;
  }

  /// Adds an alias at ([x], [y]) standing for [states] (every state, when
  /// empty) and selects it.
  String addAlias(double x, double y, {List<String> states = const []}) {
    final name = uniqueName('alias');
    editMachine(
      (m) => m.copyWith(
        aliases: [
          ...m.aliases,
          AnimatorAlias(
            name: name,
            states: states,
            all: states.isEmpty,
            x: x,
            y: y,
          ),
        ],
      ),
    );
    select(AnimatorGraphSelection.state(name));
    return name;
  }

  /// Adds a comment over [x], [y], [width] by [height] and selects it.
  void addComment(
    double x,
    double y, {
    double width = 320,
    double height = 200,
    String text = 'Comment',
  }) {
    final index = machine.comments.length;
    editMachine(
      (m) => m.copyWith(
        comments: [
          ...m.comments,
          AnimatorComment(text: text, x: x, y: y, width: width, height: height),
        ],
      ),
    );
    select(AnimatorGraphSelection.comment(index));
  }

  /// Replaces the comment at [index].
  void updateComment(int index, AnimatorComment next) => editMachine(
    (m) => m.copyWith(
      comments: [
        for (var i = 0; i < m.comments.length; i++)
          i == index ? next : m.comments[i],
      ],
    ),
  );

  /// Renames the node [name] of the machine shown — a state, sub-machine,
  /// conduit or alias — to [to], and everything that named it follows.
  void renameNode(String name, String to) {
    final kind = machine.kindOf(name);
    if (kind == null || name == to) return;
    if (kind == AnimatorNodeKind.state) {
      updateState(name, machine.stateNamed(name)!.copyWith(name: to));
      return;
    }
    if (AnimatorGraphSession.isReservedStateName(to) ||
        machine.kindOf(to) != null) {
      say('A node needs a name of its own, without "/".');
      return;
    }
    apply(
      graph.value.renameNode(
        name,
        to,
        layer: focus.value.layer,
        machine: focus.value.machine,
      ),
    );
    select(AnimatorGraphSelection.state(to));
  }

  /// Replaces the conduit [name] with [next] (its name kept).
  void updateConduit(String name, AnimatorConduit next) => editMachine(
    (m) => m.copyWith(
      conduits: [
        for (final c in m.conduits)
          c.name == name ? next.copyWith(name: name) : c,
      ],
    ),
  );

  /// Replaces the alias [name] with [next] (its name kept).
  void updateAlias(String name, AnimatorAlias next) => editMachine(
    (m) => m.copyWith(
      aliases: [
        for (final a in m.aliases)
          a.name == name ? next.copyWith(name: name) : a,
      ],
    ),
  );

  /// Removes the nodes [names] and the comments [comments] (by index) from
  /// the machine shown, with every transition, entry and alias entry that
  /// named them.
  void removeNodes(Set<String> names, {Set<int> comments = const {}}) {
    if (names.isEmpty && comments.isEmpty) return;
    editMachine((m) => withoutNodes(m, names, comments: comments));
    select(null);
  }

  /// [m] without the nodes [names] and the comments [comments], and every
  /// transition, entry and alias entry that named them.
  static AnimatorMachine withoutNodes(
    AnimatorMachine m,
    Set<String> names, {
    Set<int> comments = const {},
  }) {
    bool gone(String ref) {
      for (final n in names) {
        if (ref == n || ref.startsWith('$n${AnimatorMachine.separator}')) {
          return true;
        }
      }
      return false;
    }

    return m.copyWith(
      states: [
        for (final s in m.states)
          if (!names.contains(s.name)) s,
      ],
      machines: [
        for (final x in m.machines)
          if (!names.contains(x.name)) x,
      ],
      conduits: [
        for (final c in m.conduits)
          if (!names.contains(c.name)) c,
      ],
      aliases: [
        for (final a in m.aliases)
          if (!names.contains(a.name))
            a.copyWith(
              states: [
                for (final s in a.states)
                  if (!gone(s)) s,
              ],
            ),
      ],
      transitions: [
        for (final t in m.transitions)
          if (!names.contains(t.from) && (t.toExit || !gone(t.to))) t,
      ],
      entry: gone(m.entry) ? '' : null,
      entryTransitions: [
        for (final t in m.entryTransitions)
          if (!gone(t.to)) t,
      ],
      comments: [
        for (var i = 0; i < m.comments.length; i++)
          if (!comments.contains(i)) m.comments[i],
      ],
    );
  }

  // ── Entry ────────────────────────────────────────────────────────────────

  /// Adds an entry transition to [to] in the machine shown and selects it.
  void addEntryTransition(String to) {
    final index = machine.entryTransitions.length;
    editMachine(
      (m) => m.copyWith(
        entryTransitions: [
          ...m.entryTransitions,
          AnimatorEntryTransition(to: to),
        ],
      ),
    );
    select(AnimatorGraphSelection.entryTransition(index));
  }

  /// Replaces the entry transition at [index].
  void updateEntryTransition(int index, AnimatorEntryTransition next) =>
      editMachine(
        (m) => m.copyWith(
          entryTransitions: [
            for (var i = 0; i < m.entryTransitions.length; i++)
              i == index ? next : m.entryTransitions[i],
          ],
        ),
      );

  /// Removes the entry transition at [index].
  void removeEntryTransition(int index) {
    editMachine(
      (m) => m.copyWith(
        entryTransitions: [
          for (var i = 0; i < m.entryTransitions.length; i++)
            if (i != index) m.entryTransitions[i],
        ],
      ),
    );
    select(null);
  }

  /// A link drawn on the canvas from [from] to [to], either of them the
  /// canvas's own nodes: from Entry, the entry (or, when it has one, an
  /// entry transition); from Any State ([anyStateNode]) or a node, a
  /// transition; to the Exit ([AnimatorGraphSelection.exitNode]), one that
  /// leaves the machine. Nothing goes into Entry or Any State.
  void link(String from, String to) {
    if (to == AnimatorGraphSession.entryNode || to == anyStateNode) {
      return say(
        'Nothing leads into ${to == anyStateNode ? 'Any State' : 'Entry'}.',
      );
    }
    if (from == AnimatorGraphSelection.exitNode) {
      return say('Nothing leaves the Exit: it leads out of the machine.');
    }
    if (from == AnimatorGraphSession.entryNode) {
      if (to == AnimatorGraphSelection.exitNode) {
        return say('The entry cannot be the Exit.');
      }
      if (machine.entry.isEmpty) return setEntry(to);
      return addEntryTransition(to);
    }
    if (machine.aliasNamed(to) != null) {
      return say('An alias only leads somewhere: nothing goes into it.');
    }
    addTransition(from, to);
  }

  // ── Layers ───────────────────────────────────────────────────────────────

  /// Adds a layer over the others — an empty state to start in, so the
  /// layers below show until it plays something — and shows it.
  void addLayer({String name = 'Layer'}) {
    final g = graph.value;
    final names = {for (final l in g.allLayers) l.name};
    var unique = name, n = 2;
    while (names.contains(unique)) {
      unique = '$name $n';
      n++;
    }
    apply(
      g.copyWith(
        layers: [
          ...g.layers,
          AnimatorLayer(
            name: unique,
            machine: const AnimatorMachine(
              entry: 'empty',
              states: [
                AnimatorState(name: 'empty', empty: true, x: 260, y: 80),
              ],
            ),
          ),
        ],
      ),
    );
    goTo(AnimatorFocus(layer: g.layers.length + 1));
  }

  /// Replaces the layer at [index] (1 or more: the base layer is fixed but
  /// for its machine).
  void updateLayer(int index, AnimatorLayer next) {
    if (index < 1) return;
    final g = graph.value;
    if (next.name != g.layerAt(index).name &&
        g.allLayers.any((l) => l.name == next.name)) {
      return say('A layer needs a name of its own.');
    }
    apply(g.withLayer(index, next));
  }

  /// Removes the layer at [index] (not the base layer), showing the base.
  void removeLayer(int index) {
    final g = graph.value;
    if (index < 1 || index > g.layers.length) return;
    goTo(const AnimatorFocus());
    apply(
      g.copyWith(
        layers: [
          for (var i = 0; i < g.layers.length; i++)
            if (i != index - 1) g.layers[i],
        ],
      ),
    );
  }

  /// Moves the layer at [from] to [to] (both 1 or more).
  void moveLayer(int from, int to) {
    final g = graph.value;
    final n = g.layers.length;
    if (from < 1 || to < 1 || from > n || to > n || from == to) return;
    final layers = [...g.layers];
    final moved = layers.removeAt(from - 1);
    layers.insert(to - 1, moved);
    final showing = focus.value.layer == from;
    apply(g.copyWith(layers: layers));
    if (showing) goTo(AnimatorFocus(layer: to));
  }

  // ── What is selected ─────────────────────────────────────────────────────

  /// Deletes everything selected: nodes, transitions, entry transitions,
  /// comments.
  void deleteSelection() {
    final picked = this.picked;
    if (picked.isEmpty) return;
    final m = machine;
    final names = {
      for (final p in picked)
        if (p.isNode && m.kindOf(p.state!) != null) p.state!,
    };
    final comments = {
      for (final p in picked)
        if (p.comment != null) p.comment!,
    };
    final transitions = {
      for (final p in picked)
        if (p.isTransition) ?p.transitionInMachine(m),
    };
    final entries = {
      for (final p in picked)
        if (p.entry != null) p.entry!,
    };
    editMachine(
      (m) => withoutNodes(
        m.copyWith(
          transitions: [
            for (var i = 0; i < m.transitions.length; i++)
              if (!transitions.contains(i)) m.transitions[i],
          ],
          entryTransitions: [
            for (var i = 0; i < m.entryTransitions.length; i++)
              if (!entries.contains(i)) m.entryTransitions[i],
          ],
        ),
        names,
        comments: comments,
      ),
    );
    select(null);
  }

  /// The nodes selected, with the transitions among them and the comments,
  /// as text to paste: into this machine, another, or another graph.
  String copySelection() {
    final picked = this.picked;
    final m = machine;
    final names = {
      for (final p in picked)
        if (p.isNode && m.kindOf(p.state!) != null) p.state!,
    };
    final comments = [
      for (final p in picked)
        if (p.comment != null && p.comment! < m.comments.length)
          m.comments[p.comment!],
    ];
    final within = m.copyWith(
      states: [
        for (final s in m.states)
          if (names.contains(s.name)) s,
      ],
      machines: [
        for (final x in m.machines)
          if (names.contains(x.name)) x,
      ],
      conduits: [
        for (final c in m.conduits)
          if (names.contains(c.name)) c,
      ],
      aliases: [
        for (final a in m.aliases)
          if (names.contains(a.name)) a,
      ],
      transitions: [
        for (final t in m.transitions)
          if (names.contains(t.from) &&
              (t.toExit || names.contains(t.to.split('/').first)))
            t,
      ],
      entryTransitions: const [],
      comments: comments,
      entry: '',
    );
    return jsonEncode({'justAnimatorClipboard': 1, ...within.toJson()});
  }

  /// Pastes what [copySelection] gave into the machine shown, its top left
  /// at ([x], [y]): names taken already get new ones, and the transitions
  /// among the pasted nodes follow. Selects what was pasted; returns how
  /// many nodes. Text that is not a copy pastes nothing.
  int paste(String text, double x, double y) {
    Map<String, dynamic> json;
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic> ||
          decoded['justAnimatorClipboard'] != 1) {
        return 0;
      }
      json = decoded;
    } on FormatException {
      return 0;
    }
    final copied = AnimatorMachine.fromJson(json);
    final names = [...copied.childNames];
    if (names.isEmpty && copied.comments.isEmpty) return 0;
    // Where the copy's top left was, to put it at (x, y).
    var left = double.infinity, top = double.infinity;
    void see(double px, double py) {
      left = math.min(left, px);
      top = math.min(top, py);
    }

    for (final s in copied.states) {
      see(s.x, s.y);
    }
    for (final s in copied.machines) {
      see(s.x, s.y);
    }
    for (final s in copied.conduits) {
      see(s.x, s.y);
    }
    for (final s in copied.aliases) {
      see(s.x, s.y);
    }
    for (final c in copied.comments) {
      see(c.x, c.y);
    }
    final dx = x - left, dy = y - top;
    final taken = {...machine.childNames};
    final renamed = <String, String>{};
    for (final n in names) {
      final to = uniqueName(n, taken);
      taken.add(to);
      renamed[n] = to;
    }
    String follow(String ref) {
      final cut = ref.indexOf(AnimatorMachine.separator);
      final head = cut < 0 ? ref : ref.substring(0, cut);
      final to = renamed[head];
      if (to == null) return ref;
      return cut < 0 ? to : '$to${ref.substring(cut)}';
    }

    final before = machine.comments.length;
    editMachine(
      (m) => m.copyWith(
        states: [
          ...m.states,
          for (final s in copied.states)
            s.copyWith(
              name: renamed[s.name],
              // Renamed, it goes on playing the clip of its old name.
              clip: s.clip.isEmpty && renamed[s.name] != s.name ? s.name : null,
              x: s.x + dx,
              y: s.y + dy,
            ),
        ],
        machines: [
          ...m.machines,
          for (final s in copied.machines)
            s.copyWith(name: renamed[s.name], x: s.x + dx, y: s.y + dy),
        ],
        conduits: [
          ...m.conduits,
          for (final s in copied.conduits)
            s.copyWith(name: renamed[s.name], x: s.x + dx, y: s.y + dy),
        ],
        aliases: [
          ...m.aliases,
          for (final s in copied.aliases)
            s.copyWith(
              name: renamed[s.name],
              states: [for (final r in s.states) follow(r)],
              x: s.x + dx,
              y: s.y + dy,
            ),
        ],
        transitions: [
          ...m.transitions,
          for (final t in copied.transitions)
            t.copyWith(
              from: follow(t.from),
              to: t.toExit ? t.to : follow(t.to),
            ),
        ],
        comments: [
          ...m.comments,
          for (final c in copied.comments) c.copyWith(x: c.x + dx, y: c.y + dy),
        ],
      ),
    );
    selectAll([
      for (final n in renamed.values) AnimatorGraphSelection.state(n),
      for (var i = 0; i < copied.comments.length; i++)
        AnimatorGraphSelection.comment(before + i),
    ]);
    return names.length;
  }

  /// Pastes a copy of what is selected beside it.
  int duplicateSelection() {
    final m = machine;
    var left = double.infinity, top = double.infinity;
    for (final p in picked) {
      if (!p.isNode) continue;
      final at = nodePosition(m, p.state!);
      if (at == null) continue;
      left = math.min(left, at.$1);
      top = math.min(top, at.$2);
    }
    if (!left.isFinite) return 0;
    return paste(copySelection(), left + 40, top + 40);
  }

  /// Where node [name] of [machine] sits; null when there is none.
  static (double, double)? nodePosition(AnimatorMachine machine, String name) {
    final s = machine.stateNamed(name);
    if (s != null) return (s.x, s.y);
    final m = machine.machineNamed(name);
    if (m != null) return (m.x, m.y);
    final c = machine.conduitNamed(name);
    if (c != null) return (c.x, c.y);
    final a = machine.aliasNamed(name);
    if (a != null) return (a.x, a.y);
    return null;
  }
}
