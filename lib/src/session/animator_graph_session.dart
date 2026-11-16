import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:just_editor_core/just_editor_core.dart'
    show PackageAssetPaths, ProjectFiles;
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart'
    show ModelData, loadModelData, modelClipNamesOf, rootSpeedOf;

import 'animator_graph_selection.dart';

/// One open animator graph. The graph itself is immutable, so an edit is a
/// new graph and undo is the list of old ones.
///
/// The session looks at one machine at a time — [focus]: a layer, and a
/// sub-machine in it by its path — and its state and transition edits are
/// made in that one ([machine]). Parameters are the graph's, shared by
/// every layer.
///
/// Every edit names a state or a parameter by its name, and reaches the
/// first of that name — the one the engine plays — so a file with two of
/// one name (written by hand, or merged) loses neither by an edit;
/// [renameDuplicates] gives the later ones names of their own.
class AnimatorGraphSession {
  /// A session on [graph], saved at [path] (relative to [root], the working
  /// directory when null) once it has one. A parameter can be bound to
  /// what [bindings] offers: the engine's own when null. A state can run
  /// what [behaviours] holds: nothing is offered when null.
  AnimatorGraphSession(
    AnimatorGraph graph, {
    this.path,
    String? root,
    AnimatorBindings? bindings,
    this.behaviours,
  }) : root = (root ?? Directory.current.path).replaceAll('\\', '/'),
       bindings = bindings ?? AnimatorBindings.builtIn,
       graph = Signal(graph, debugLabel: 'animatorGraph') {
    _saved = graph;
  }

  /// The project root, absolute, with `/` between parts.
  final String root;

  /// What a parameter can be bound to: the edited engine's bindings (the
  /// engine's own when none were given).
  final AnimatorBindings bindings;

  /// The game code a state can run: the edited engine's
  /// (`context.animatorBehaviours`); null when there is none to offer.
  final AnimatorBehaviours? behaviours;

  /// Project-relative path of the `.animator.json`; null until first saved.
  String? path;

  /// The graph as it is now. Every edit sets a new one.
  final Signal<AnimatorGraph> graph;

  /// Where the session is in the graph: which layer, which machine in it.
  final Signal<AnimatorFocus> focus = Signal(
    const AnimatorFocus(),
    debugLabel: 'animatorFocus',
  );

  /// What the inspector shows: the last thing selected; null for nothing.
  final Signal<AnimatorGraphSelection?> selection = Signal(
    null,
    debugLabel: 'graphSelection',
  );

  /// Everything selected together, [selection] among them. Kept by
  /// [select]; one set straight into [selection] counts alone.
  final Signal<Set<AnimatorGraphSelection>> selected = Signal(
    const {},
    debugLabel: 'graphSelected',
  );

  /// The last thing the session has to say — "Saved", "A state needs a
  /// name of its own" — for a toast. Said again even when it is the same.
  final Signal<String?> message = Signal(null, debugLabel: 'graphMessage');

  /// The clips the graph's atlas or model has, as the game names them:
  /// what [refreshClips] last read. Empty until then, and when the graph
  /// names no clip source or it cannot be read.
  final Signal<List<String>> clips = Signal(
    const [],
    debugLabel: 'animatorClips',
  );

  /// Clips of the project's other 3-D models a state can play on the
  /// graph's model (`<model>#<clip>` — moved over by bone name, or
  /// retargeted through the two rigs), as [refreshClips] last found them;
  /// empty when the graph's source is not a 3-D model.
  final Signal<List<String>> externalClips = Signal(
    const [],
    debugLabel: 'animatorExternalClips',
  );

  /// The project's bone mask files (`.bonemask.json`), project-relative
  /// and sorted, as [refreshMaskFiles] last found them: what a layer's
  /// mask can name.
  final Signal<List<String>> maskFiles = Signal(
    const [],
    debugLabel: 'animatorMaskFiles',
  );

  /// Opens the bone mask at a path (null: a new one) where it is edited;
  /// whether something could. Set by the window the session is shown in.
  bool Function(String? path)? editMask;

  /// Finds the project's bone mask files again, away from the UI thread.
  Future<void> refreshMaskFiles() async {
    final found = await filesEnding(root, '.${BoneMaskFile.extension}');
    if (_disposed) return;
    if (found.length == maskFiles.value.length &&
        found.every(maskFiles.value.contains)) {
      return;
    }
    maskFiles.value = found;
  }

  /// Every file under [root]'s `assets/` whose name ends in [ending],
  /// project-relative and sorted.
  static Future<List<String>> filesEnding(String root, String ending) async {
    final dir = Directory('$root/assets');
    final found = <String>[];
    if (!await dir.exists()) return found;
    try {
      await for (final f in dir.list(recursive: true, followLinks: false)) {
        final path = f.path.replaceAll(r'\', '/');
        if (f is File && path.toLowerCase().endsWith(ending)) {
          found.add(path.substring(root.length + 1));
        }
      }
    } on FileSystemException {
      return found;
    }
    return found..sort();
  }

  /// Each of [clips]' length in seconds, as [refreshClips] last read them:
  /// an atlas clip's frames added up, a model's animation to its last key.
  final Signal<Map<String, double>> clipLengths = Signal(
    const {},
    debugLabel: 'animatorClipLengths',
  );

  final List<AnimatorGraph> _undo = [];
  final List<AnimatorGraph> _redo = [];
  late AnimatorGraph _saved;

  /// The file ending of an animator graph.
  static const String extension = 'animator.json';

  /// The canvas's Entry node. Not a state: no state may be called this.
  static const String entryNode = '\u0000entry';

  /// How many steps undo keeps.
  static const int maxUndoSteps = 200;

  AnimatorGraph get _g => graph.value;

  /// The machine the session shows: [focus]'s; the base layer's when that
  /// is no longer in the graph.
  AnimatorMachine get machine => machineOf(_g, focus.value) ?? _g.base;

  /// The layer the session shows.
  AnimatorLayer get layer {
    final i = focus.value.layer;
    return i < _g.allLayers.length ? _g.layerAt(i) : _g.layerAt(0);
  }

  /// The machine [at] names in [graph], or null when it is not there.
  static AnimatorMachine? machineOf(AnimatorGraph graph, AnimatorFocus at) {
    if (at.layer < 0 || at.layer >= graph.allLayers.length) return null;
    return graph.layerAt(at.layer).machine.machineAt(at.machine);
  }

  /// [graph] (the current one when null) with the machine [focus] shows
  /// replaced by [next].
  AnimatorGraph withMachine(AnimatorMachine next, [AnimatorGraph? graph]) {
    final g = graph ?? _g;
    final at = focus.value;
    if (machineOf(g, at) == null) return g;
    final l = g.layerAt(at.layer);
    return g.withLayer(
      at.layer,
      l.copyWith(machine: l.machine.updateAt(at.machine, (_) => next)),
    );
  }

  /// Applies [edit] to the machine [focus] shows, as one step.
  void editMachine(AnimatorMachine Function(AnimatorMachine m) edit) =>
      apply(withMachine(edit(machine)));

  /// Whether the graph differs from the one last saved or opened.
  bool get isDirty => !identical(_saved, graph.value);

  /// Whether there is a step to undo.
  bool get canUndo => _undo.isNotEmpty;

  /// Whether there is a step to redo.
  bool get canRedo => _redo.isNotEmpty;

  /// The file's name, or what a graph not yet saved is called.
  String get fileName => path?.split('/').last ?? 'Untitled.$extension';

  /// [fileName], with a dot while there is work not saved.
  String get title => isDirty ? '$fileName •' : fileName;

  /// Puts [text] in [message].
  void say(String text) => message.forceSet(text);

  /// Replaces the graph, as one undo step.
  void apply(AnimatorGraph next) {
    final atlas = _g.atlasPath;
    _undo.add(graph.value);
    if (_undo.length > maxUndoSteps) _undo.removeAt(0);
    _redo.clear();
    graph.value = next;
    _clipSourceMaybeChanged(atlas);
  }

  /// Takes the last step back. A node being dragged goes back where the
  /// drag began instead: that drag is what is taken back.
  void undo() {
    if (_cancelDrag()) return;
    if (_undo.isEmpty) return;
    final atlas = _g.atlasPath;
    _redo.add(graph.value);
    graph.value = _undo.removeLast();
    _dropStaleSelection();
    _clipSourceMaybeChanged(atlas);
  }

  /// Does again the last step undone. A node being dragged goes back where
  /// the drag began, and nothing is redone.
  void redo() {
    if (_cancelDrag()) return;
    if (_redo.isEmpty) return;
    final atlas = _g.atlasPath;
    _undo.add(graph.value);
    graph.value = _redo.removeLast();
    _dropStaleSelection();
    _clipSourceMaybeChanged(atlas);
  }

  void _dropStaleSelection() {
    if (machineOf(_g, focus.value) == null) {
      focus.value = const AnimatorFocus();
    }
    final m = machine;
    final s = selection.value;
    if (s != null && !s.isInMachine(m)) selection.value = null;
    final kept = {
      for (final x in selected.value)
        if (x.isInMachine(m)) x,
    };
    if (kept.length != selected.value.length) selected.value = kept;
  }

  // ── Selecting and moving about ───────────────────────────────────────────

  /// Everything selected: [selected], or [selection] alone when that was
  /// set by itself.
  Set<AnimatorGraphSelection> get picked {
    final one = selection.value;
    final many = selected.value;
    if (one == null) return many;
    return many.contains(one) ? many : {one};
  }

  /// Selects [what] — or, with [additive], adds it to what is selected (or
  /// takes it away, when it already is).
  void select(AnimatorGraphSelection? what, {bool additive = false}) {
    if (what == null) {
      selection.value = null;
      selected.value = const {};
      return;
    }
    if (!additive) {
      selected.value = {what};
      selection.value = what;
      return;
    }
    final now = {...picked};
    if (!now.remove(what)) now.add(what);
    selected.value = now;
    selection.value = now.contains(what) ? what : now.lastOrNull;
  }

  /// Selects all of [what] together, the last of it for the inspector.
  void selectAll(Iterable<AnimatorGraphSelection> what) {
    final all = what.toSet();
    selected.value = all;
    selection.value = all.lastOrNull;
  }

  /// Shows the machine [at], and drops the selection.
  void goTo(AnimatorFocus at) {
    if (machineOf(_g, at) == null) return;
    _cancelDrag();
    focus.value = at;
    select(null);
  }

  /// Shows the sub-machine [name] of the machine shown.
  void enterMachine(String name) {
    if (machine.machineNamed(name) == null) return;
    goTo(focus.value.into(name));
  }

  /// Shows the machine around the one shown; nothing at a layer's own.
  void up() {
    final at = focus.value;
    if (at.machine.isEmpty) return;
    goTo(at.upTo(at.path.length - 1));
  }

  // ── States ───────────────────────────────────────────────────────────────

  /// Whether [name] cannot be a state's: empty, or a name the graph uses
  /// for something else — [AnimatorTransition.anyState], which a saved
  /// transition reads as "from any state", the canvas's [entryNode], or a
  /// name holding `/`, which paths through sub-machines use.
  static bool isReservedStateName(String name) =>
      name.isEmpty ||
      name == AnimatorTransition.anyState ||
      name == entryNode ||
      name == AnimatorGraphSelection.exitNode ||
      name.contains(AnimatorMachine.separator);

  /// A name like [base] no node of the machine shown has (nor any in
  /// [taken], when given instead).
  String uniqueName(String base, [Set<String>? taken]) {
    if (isReservedStateName(base)) base = 'state';
    final m = machine;
    bool has(String n) => taken?.contains(n) ?? m.kindOf(n) != null;
    var name = base, n = 2;
    while (has(name)) {
      name = '$base$n';
      n++;
    }
    return name;
  }

  int _stateIndex(String name) =>
      machine.states.indexWhere((s) => s.name == name);

  /// The machine shown's states with the first called [name] replaced by
  /// [next] — or left out, when [next] is null.
  List<AnimatorState> _statesWith(String name, AnimatorState? next) {
    final states = machine.states;
    final at = _stateIndex(name);
    return [
      for (var i = 0; i < states.length; i++)
        if (i != at) states[i] else ?next,
    ];
  }

  /// Adds a state at ([x], [y]). Named after [clip] when given, so the state
  /// plays the clip it is named for without saying so twice.
  String addState(double x, double y, {String? clip, bool empty = false}) {
    final name = uniqueName(
      empty
          ? 'empty'
          : clip == null || clip.isEmpty
          ? 'state'
          : clip,
    );
    editMachine(
      (m) => m.copyWith(
        states: [
          ...m.states,
          AnimatorState(
            name: name,
            clip: clip != null && clip != name ? clip : '',
            empty: empty,
            x: x,
            y: y,
          ),
        ],
        entry: m.states.isEmpty && m.machines.isEmpty ? name : m.entry,
      ),
    );
    select(AnimatorGraphSelection.state(name));
    return name;
  }

  /// One state per clip not already played by some state of the machine
  /// shown, laid out in a row.
  int addStatesForClips(List<String> clips) {
    final m = machine;
    final have = {for (final s in m.states) s.clipName};
    final missing = [
      for (final c in clips)
        if (!have.contains(c) && c.isNotEmpty) c,
    ];
    if (missing.isEmpty) return 0;
    var next = m;
    var x = 260.0 + m.states.length * 40;
    for (final clip in missing) {
      // Named for its clip, unless a node already has that name — one
      // that plays another clip — or the name is not one a state can have:
      // then a name of its own, and the clip said.
      final name = uniqueName(clip, {...next.childNames});
      next = next.copyWith(
        states: [
          ...next.states,
          AnimatorState(
            name: name,
            clip: name == clip ? '' : clip,
            x: x,
            y: 80.0 + next.states.length % 3 * 90,
          ),
        ],
        entry: next.states.isEmpty && next.entry.isEmpty ? name : next.entry,
      );
      x += 170;
    }
    apply(withMachine(next));
    return missing.length;
  }

  /// Replaces the state called [name] with [next], as one step.
  ///
  /// A rename follows through every transition, entry and path that named
  /// it, here and in the machines around this one. A state that played the
  /// clip of its own name — `clip` empty — goes on playing that clip under
  /// its new name: the old name is written into its clip.
  void updateState(String name, AnimatorState next) {
    final old = machine.stateNamed(name);
    if (old == null) return;
    final renamed = next.name != name;
    if (renamed) {
      if (isReservedStateName(next.name) || machine.kindOf(next.name) != null) {
        return say(
          next.name == AnimatorTransition.anyState
              ? '"*" stands for any state in a transition: a state needs '
                    'another name.'
              : next.name.contains(AnimatorMachine.separator)
              ? '"/" joins the names of a path: a state needs a name '
                    'without it.'
              : 'A state needs a name of its own.',
        );
      }
      if (old.clip.isEmpty && next.clip.isEmpty) {
        next = next.copyWith(clip: name);
      }
    }
    final m = machine;
    final alone = m.states.where((s) => s.name == name).length == 1;
    AnimatorGraph g;
    if (!renamed) {
      g = withMachine(m.copyWith(states: _statesWith(name, next)));
    } else if (alone) {
      // Every name and path that led to it, here and above, follows.
      g = _g.renameNode(
        name,
        next.name,
        layer: focus.value.layer,
        machine: focus.value.machine,
      );
      final renamedState = next;
      g = withMachine(
        machineOf(g, focus.value)!.copyWith(
          states: [
            for (final s in machineOf(g, focus.value)!.states)
              s.name == renamedState.name ? renamedState : s,
          ],
        ),
        g,
      );
    } else {
      // Two of one name: the first is renamed, and what named it here
      // follows to it.
      g = withMachine(
        m.copyWith(
          states: _statesWith(name, next),
          transitions: [
            for (final t in m.transitions)
              t.copyWith(
                from: t.from == name ? next.name : t.from,
                to: t.to == name ? next.name : t.to,
              ),
          ],
          entry: m.entry == name ? next.name : null,
        ),
      );
    }
    apply(g);
    if (renamed) select(AnimatorGraphSelection.state(next.name));
  }

  /// Moves a node without an undo step per pixel: [commit] once, at the end
  /// of the drag.
  void moveState(String name, double x, double y, {required bool commit}) {
    final now = machine.stateNamed(name);
    if (now == null) return;
    final next = withMachine(
      machine.copyWith(
        states: _statesWith(name, now.copyWith(x: x, y: y)),
      ),
    );
    _dragTo(next, commit: commit);
  }

  /// Shows [next] during a drag, or — [commit] — makes it the one step the
  /// drag is.
  void _dragTo(AnimatorGraph next, {required bool commit}) {
    if (commit) {
      // One step back is where the node was before the drag began, not
      // where it was a pixel ago.
      _undo.add(_dragBase ?? graph.value);
      if (_undo.length > maxUndoSteps) _undo.removeAt(0);
      _dragBase = null;
      _redo.clear();
      graph.value = next;
    } else {
      _dragBase ??= graph.value;
      graph.value = next;
    }
  }

  /// The graph as it was before the drag going on began; the graph now
  /// when none is.
  AnimatorGraph get dragBase => _dragBase ?? graph.value;

  /// Moves the nodes [names] (and comments [comments], by index) of the
  /// machine shown by [dx], [dy] from where they were when the drag began;
  /// [commit] once, at its end, as one step.
  void moveNodes(
    Set<String> names,
    double dx,
    double dy, {
    Set<int> comments = const {},
    required bool commit,
  }) {
    final base = machineOf(dragBase, focus.value);
    if (base == null) return;
    final next = base.copyWith(
      states: [
        for (final s in base.states)
          names.contains(s.name) ? s.copyWith(x: s.x + dx, y: s.y + dy) : s,
      ],
      machines: [
        for (final m in base.machines)
          names.contains(m.name) ? m.copyWith(x: m.x + dx, y: m.y + dy) : m,
      ],
      conduits: [
        for (final c in base.conduits)
          names.contains(c.name) ? c.copyWith(x: c.x + dx, y: c.y + dy) : c,
      ],
      aliases: [
        for (final a in base.aliases)
          names.contains(a.name) ? a.copyWith(x: a.x + dx, y: a.y + dy) : a,
      ],
      comments: [
        for (var i = 0; i < base.comments.length; i++)
          comments.contains(i)
              ? base.comments[i].copyWith(
                  x: base.comments[i].x + dx,
                  y: base.comments[i].y + dy,
                )
              : base.comments[i],
      ],
    );
    _dragTo(withMachine(next, dragBase), commit: commit);
  }

  /// Ends a drag of [name] that stopped without a release — the pointer
  /// lost: where the node got to stays, as the one step the drag is.
  void endMove(String name) {
    if (_dragBase == null) return;
    _dragTo(graph.value, commit: true);
  }

  AnimatorGraph? _dragBase;

  /// Puts a node being dragged back where the drag began; false when no
  /// drag is going on.
  bool _cancelDrag() {
    final base = _dragBase;
    if (base == null) return false;
    _dragBase = null;
    graph.value = base;
    return true;
  }

  /// Removes the state called [name], and every transition to or from it.
  void removeState(String name) {
    if (machine.stateNamed(name) == null) return;
    // Its transitions go only when no other state of that name is left to
    // take them over.
    final m = machine;
    final last = m.states.where((s) => s.name == name).length == 1;
    editMachine(
      (m) => m.copyWith(
        states: _statesWith(name, null),
        transitions: !last
            ? null
            : [
                for (final t in m.transitions)
                  if (t.from != name && t.to != name) t,
              ],
        entry: last && m.entry == name ? '' : null,
      ),
    );
    select(null);
  }

  /// Makes [name] the state an animator starts the machine shown in.
  void setEntry(String name) => editMachine((m) => m.copyWith(entry: name));

  /// Gives every state (in every layer and machine) and parameter that
  /// shares its name with an earlier one a name of its own — `hit2`,
  /// `hit3` — as one step. Transitions and conditions keep reaching the
  /// first of each name, the one the engine played. Returns how many were
  /// renamed.
  int renameDuplicates() {
    var renamed = 0;
    AnimatorMachine fix(AnimatorMachine m) {
      final names = <String>{};
      final states = <AnimatorState>[];
      for (final s in m.states) {
        if (names.add(s.name)) {
          states.add(s);
          continue;
        }
        var name = s.name, n = 2;
        while (names.contains(name) || m.kindOf(name) != null) {
          name = '${s.name}$n';
          n++;
        }
        names.add(name);
        // The clip it played stays its clip.
        states.add(s.copyWith(name: name, clip: s.clipName));
        renamed++;
      }
      return m.copyWith(
        states: states,
        machines: [for (final c in m.machines) fix(c)],
      );
    }

    var next = _g.withBase(fix(_g.base));
    next = next.copyWith(
      layers: [
        for (final l in next.layers) l.copyWith(machine: fix(l.machine)),
      ],
    );
    final paramNames = <String>{};
    final parameters = <AnimatorParameter>[];
    for (final p in _g.parameters) {
      if (paramNames.add(p.name)) {
        parameters.add(p);
        continue;
      }
      var name = p.name, n = 2;
      while (paramNames.contains(name) ||
          _g.parameters.any((o) => o.name == name)) {
        name = '${p.name}$n';
        n++;
      }
      paramNames.add(name);
      parameters.add(p.copyWith(name: name));
      renamed++;
    }
    if (renamed > 0) apply(next.copyWith(parameters: parameters));
    return renamed;
  }

  // ── Transitions ──────────────────────────────────────────────────────────

  /// Adds [from] → [to] in the machine shown and selects it: from Any State
  /// (`*`), a state, a sub-machine (taken when it exits), a conduit or an
  /// alias; to a state, a sub-machine (entered by its entry), a conduit, or
  /// the machine's Exit ([AnimatorGraphSelection.exitNode]). A state may
  /// lead to itself — it starts again. One that already exists is selected
  /// instead.
  void addTransition(String from, String to) {
    final exit = to == AnimatorGraphSelection.exitNode;
    if (from == AnimatorTransition.anyState && exit) {
      return say('Any State cannot lead to the Exit.');
    }
    final m = machine;
    final existing = m.transitions.indexWhere(
      (t) => t.from == from && (exit ? t.toExit : !t.toExit && t.to == to),
    );
    if (existing < 0) {
      final fromKind = m.kindOf(from);
      // A state's starts as "when the clip ends": harmless, and visibly a
      // transition, until the author gives it conditions. A conduit's or a
      // sub-machine's is tried when reached.
      final exitTime =
          fromKind == AnimatorNodeKind.state ||
          from == AnimatorTransition.anyState;
      editMachine(
        (m) => m.copyWith(
          transitions: [
            ...m.transitions,
            AnimatorTransition(
              from: from,
              to: exit ? '' : to,
              toExit: exit,
              hasExitTime: exitTime,
            ),
          ],
        ),
      );
    }
    select(AnimatorGraphSelection.transition(from, to));
  }

  /// Replaces the transition at [index] of the machine shown with [next],
  /// as one step.
  void updateTransition(int index, AnimatorTransition next) {
    final was = AnimatorGraphSelection.ofIndex(machine, index);
    editMachine(
      (m) => m.copyWith(
        transitions: [
          for (var i = 0; i < m.transitions.length; i++)
            i == index ? next : m.transitions[i],
        ],
      ),
    );
    // The one edited stays selected, though its ends may have moved.
    if (selection.value == was ||
        selection.value ==
            AnimatorGraphSelection.of(machine.transitions[index])) {
      select(AnimatorGraphSelection.ofIndex(machine, index));
    }
  }

  /// Removes the transition at [index] of the machine shown.
  void removeTransition(int index) {
    editMachine(
      (m) => m.copyWith(
        transitions: [
          for (var i = 0; i < m.transitions.length; i++)
            if (i != index) m.transitions[i],
        ],
      ),
    );
    select(null);
  }

  // ── Parameters ───────────────────────────────────────────────────────────

  /// Adds a parameter called [name] — or `name2`, `name3`… when that is
  /// taken — of [type], bound to [binding] when given.
  void addParameter({
    String name = 'param',
    AnimatorParameterType type = AnimatorParameterType.float,
    String? binding,
  }) {
    var unique = name, n = 2;
    while (_g.parameterNamed(unique) != null) {
      unique = '$name$n';
      n++;
    }
    apply(
      _g.copyWith(
        parameters: [
          ..._g.parameters,
          AnimatorParameter(name: unique, type: type, binding: binding),
        ],
      ),
    );
  }

  int _parameterIndex(String name) =>
      _g.parameters.indexWhere((p) => p.name == name);

  /// Replaces the parameter called [name] with [next], as one step. A
  /// rename follows through everything in every layer that reads it:
  /// conditions, blend trees, speeds, cycle offsets, drivers, layer
  /// weights.
  void updateParameter(String name, AnimatorParameter next) {
    final at = _parameterIndex(name);
    if (at < 0) return;
    final renamed = next.name != name;
    if (renamed &&
        (next.name.isEmpty || _g.parameterNamed(next.name) != null)) {
      return say('A parameter needs a name of its own.');
    }
    if (next.defaultValue case final num v when !v.isFinite) {
      return say(
        'The default of "${next.name}" must be a finite number, not $v.',
      );
    }
    var g = _g;
    if (renamed) {
      // The rest of the graph follows; the first of the name is this one.
      g = g.renameParameter(name, next.name);
      g = g.copyWith(
        parameters: [
          for (var i = 0; i < _g.parameters.length; i++)
            i == at ? next : _g.parameters[i],
        ],
      );
    } else {
      g = g.copyWith(
        parameters: [
          for (var i = 0; i < _g.parameters.length; i++)
            i == at ? next : _g.parameters[i],
        ],
      );
    }
    apply(g);
  }

  /// Makes the parameter called [name] hold a [type], keeping its default
  /// as that type reads it — a float's 2.5 is the int 2, a bool's true the
  /// number 1 — rather than dropping it.
  void changeParameterType(String name, AnimatorParameterType type) {
    final p = _g.parameterNamed(name);
    if (p == null || p.type == type) return;
    final was = p.defaultValue;
    final Object? kept = was == null
        ? null
        : switch (type) {
            AnimatorParameterType.float => AnimatorParameter.asNumber(was),
            AnimatorParameterType.int => AnimatorParameter.asNumber(
              was,
            ).truncate(),
            AnimatorParameterType.bool ||
            AnimatorParameterType.trigger => AnimatorParameter.asBool(was),
          };
    updateParameter(
      name,
      AnimatorParameter(
        name: p.name,
        type: type,
        defaultValue: kept,
        binding: p.binding,
      ),
    );
  }

  /// Sets the value the parameter called [name] starts at: a finite number
  /// for a number, a bool for a bool or a trigger; null takes it back to
  /// zero / false.
  void setParameterDefault(String name, Object? value) {
    final p = _g.parameterNamed(name);
    if (p == null) return;
    updateParameter(
      name,
      value == null
          ? p.copyWith(clearDefaultValue: true)
          : p.copyWith(defaultValue: value),
    );
  }

  /// Removes a parameter and every condition, in every layer and machine,
  /// that tested it. A blend tree that blended by it keeps its motions but
  /// no longer names it: the graph's problems say so, until another
  /// parameter is picked.
  void removeParameter(String name) {
    final at = _parameterIndex(name);
    if (at < 0) return;
    // What tested it goes only when no other parameter of that name is
    // left to be tested instead.
    final last = _g.parameters.where((p) => p.name == name).length == 1;
    var next = _g.copyWith(
      parameters: [
        for (var i = 0; i < _g.parameters.length; i++)
          if (i != at) _g.parameters[i],
      ],
    );
    if (last) {
      AnimatorMachine drop(AnimatorMachine m) => m.copyWith(
        states: [
          for (final st in m.states)
            st.blend == null ||
                    (st.blend!.parameter != name &&
                        st.blend!.parameterY != name)
                ? st
                : st.copyWith(
                    blend: st.blend!.copyWith(
                      parameter: st.blend!.parameter == name ? '' : null,
                      parameterY: st.blend!.parameterY == name ? '' : null,
                    ),
                  ),
        ],
        transitions: [
          for (final t in m.transitions)
            t.copyWith(
              conditions: [
                for (final c in t.conditions)
                  if (c.parameter != name) c,
              ],
            ),
        ],
        entryTransitions: [
          for (final t in m.entryTransitions)
            t.copyWith(
              conditions: [
                for (final c in t.conditions)
                  if (c.parameter != name) c,
              ],
            ),
        ],
        machines: [for (final c in m.machines) drop(c)],
      );
      next = next
          .withBase(drop(next.base))
          .copyWith(
            layers: [
              for (final l in next.layers) l.copyWith(machine: drop(l.machine)),
            ],
          );
    }
    apply(next);
  }

  /// [state] blending by a number parameter: a 1-D tree with its current
  /// clip as the one motion, to add to. Says so when there is no number
  /// parameter to blend by.
  void addBlendTree(AnimatorState state) {
    final numbers = [
      for (final p in _g.parameters)
        if (p.type == AnimatorParameterType.float ||
            p.type == AnimatorParameterType.int)
          p.name,
    ];
    if (numbers.isEmpty) {
      return say('Add a number parameter to blend by first.');
    }
    updateState(
      state.name,
      state.copyWith(
        blend: AnimatorBlendTree(
          parameter: numbers.first,
          motions: [AnimatorBlendMotion(clip: state.clipName)],
        ),
      ),
    );
  }

  /// A condition that makes sense for [parameter]'s type, to start from.
  AnimatorCondition defaultConditionFor(AnimatorParameter parameter) =>
      switch (parameter.type) {
        AnimatorParameterType.float ||
        AnimatorParameterType.int => AnimatorCondition(
          parameter: parameter.name,
          op: AnimatorOp.greater,
          value: 0,
        ),
        _ => AnimatorCondition(parameter: parameter.name),
      };

  // ── Numbers a file can hold ──────────────────────────────────────────────

  /// What in [graph] holds a number a file cannot — infinity, or not a
  /// number at all — said as the field it is in; null when nothing does.
  static String? nonFiniteField(AnimatorGraph graph) {
    String? check(String what, num? v) =>
        v == null || v.isFinite ? null : '$what is $v';
    String? tree(String where, AnimatorBlendTree t, int depth) {
      for (var i = 0; i < t.motions.length; i++) {
        final m = t.motions[i];
        final motion = '$where: blend motion ${i + 1}';
        final bad =
            check('$motion threshold', m.threshold) ??
            check('$motion x', m.x) ??
            check('$motion y', m.y) ??
            check('$motion speed', m.speed) ??
            (m.tree == null || depth > 8
                ? null
                : tree(motion, m.tree!, depth + 1));
        if (bad != null) return bad;
      }
      return null;
    }

    String? inMachine(AnimatorMachine machine, String prefix) {
      for (final s in machine.states) {
        final where = 'State "$prefix${s.name}"';
        final found =
            check('$where: Speed', s.speed) ??
            check('$where: x', s.x) ??
            check('$where: y', s.y) ??
            check('$where: cycle offset', s.cycleOffset);
        if (found != null) return found;
        for (final e in s.events) {
          final bad = check('$where: event "${e.name}"', e.at);
          if (bad != null) return bad;
        }
        for (final w in s.windows) {
          final bad =
              check('$where: window "${w.name}" start', w.from) ??
              check('$where: window "${w.name}" end', w.to);
          if (bad != null) return bad;
        }
        if (s.blend case final t?) {
          final bad = tree(where, t, 0);
          if (bad != null) return bad;
        }
      }
      for (final t in machine.transitions) {
        final where =
            '$prefix${t.isFromAny ? 'Any State' : t.from} → '
            '${t.toExit ? 'Exit' : t.to}';
        final found =
            check('$where: exit time', t.exitTime) ??
            check('$where: Blend (s)', t.duration) ??
            check('$where: offset', t.offset);
        if (found != null) return found;
        for (final c in t.conditions) {
          if (c.value case final num v when !v.isFinite) {
            return '$where: the condition on "${c.parameter}" is $v';
          }
        }
      }
      for (final m in machine.machines) {
        final found =
            check('Machine "$prefix${m.name}": x', m.x) ??
            check('Machine "$prefix${m.name}": y', m.y) ??
            inMachine(m, '$prefix${m.name}/');
        if (found != null) return found;
      }
      return null;
    }

    final base = inMachine(graph.base, '');
    if (base != null) return base;
    for (final l in graph.layers) {
      final found =
          check('Layer "${l.name}": weight', l.weight) ??
          inMachine(l.machine, '${l.name}: ');
      if (found != null) return found;
    }
    for (final p in graph.parameters) {
      if (p.defaultValue case final num v when !v.isFinite) {
        return 'Parameter "${p.name}": its default is $v';
      }
    }
    return null;
  }

  // ── Where clip names come from ───────────────────────────────────────────

  String? _clipsOf;
  String? _clipsStamp;
  int _clipsTicket = 0;
  bool _disposed = false;

  void _clipSourceMaybeChanged(String atlasBefore) {
    if (_g.atlasPath.trim() != atlasBefore.trim()) refreshClips();
  }

  /// Reads [clips] again when the clip source has changed since the last
  /// read — another path, or the file's time or size — and not otherwise.
  /// The reading is done away from the UI thread; a view can call this as
  /// often as it likes to notice a file written by another tool.
  Future<void> refreshClips() async {
    final atlas = _g.atlasPath.trim();
    final ticket = ++_clipsTicket;
    final stamp = await _stampOf(atlas);
    if (ticket != _clipsTicket || _disposed) return;
    if (atlas == _clipsOf && stamp == _clipsStamp) return;
    final read = await readClips();
    final external = await _readExternalClips(atlas);
    if (ticket != _clipsTicket || _disposed) return;
    externalClips.value = external.names;
    _clipsOf = atlas;
    _clipsStamp = stamp;
    clipLengths.value = {...external.lengths, ...read.lengths};
    clips.value = read.names;
  }

  /// The clips of the project's 3-D models other than [own], as
  /// `<model>#<clip>` keys with their lengths; none when [own] is not a 3-D
  /// model.
  Future<({List<String> names, Map<String, double> lengths})>
  _readExternalClips(String own) async {
    final names = <String>[];
    final lengths = <String, double>{};
    final lower = own.toLowerCase();
    if (!lower.endsWith('.glb') && !lower.endsWith('.gltf')) {
      return (names: names, lengths: lengths);
    }
    final models = [
      ...await filesEnding(root, '.glb'),
      ...await filesEnding(root, '.gltf'),
    ]..sort();
    for (final m in models) {
      if (m == own) continue;
      final read = await readClipsOf(root, m);
      for (final c in read.names) {
        final key = ClipRef(c, source: m).key;
        names.add(key);
        final length = read.lengths[c];
        if (length != null) lengths[key] = length;
      }
    }
    return (names: names, lengths: lengths);
  }

  Future<String?> _stampOf(String atlas) async {
    if (atlas.isEmpty) return null;
    try {
      final stat = await PackageAssetPaths.of(root).file(atlas).stat();
      if (stat.type == FileSystemEntityType.notFound) return null;
      return '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
    } on FileSystemException {
      return null;
    }
  }

  /// The clips of the graph's atlas or model, as the game names them; empty
  /// when there is none or it cannot be read. Reads the file every time
  /// (away from the UI thread): [refreshClips] keeps [clips] up to date
  /// without that.
  ///
  /// The names come from the engine's own readers — an atlas's from its
  /// parser ([AtlasParser]), a 3-D model's from [modelClipNamesOf] — so
  /// they are the ones a game playing it has. A model's clip named "" is
  /// left out: an empty clip means "the clip of the state's own name", so
  /// no state could play it.
  Future<List<String>> readClipNames() async => (await readClips()).names;

  /// Lays out the 1-D blend tree of the state called [stateName] by how
  /// fast each motion's clip moves the root on the graph's 3-D model —
  /// its root speed (m/s), times the motion's speed: a walk at 1.4, a run
  /// at 4. The bone is the graph's root motion's, else the skeleton's
  /// root. Returns how many motions it set: 0 when the source is no model,
  /// the state has no 1-D tree, or no clip of it travels.
  Future<int> thresholdsFromRootSpeed(String stateName) async {
    final source = _g.atlasPath.trim();
    final lower = source.toLowerCase();
    if (!lower.endsWith('.glb') && !lower.endsWith('.gltf')) return 0;
    final state = machine.stateNamed(stateName);
    final tree = state?.blend;
    if (state == null || tree == null || tree.isTwoD) return 0;
    final ModelData data;
    try {
      final file = PackageAssetPaths.of(root).absolute(source);
      data = await loadModelData(await File(file).readAsBytes(), name: source);
    } catch (_) {
      return 0;
    }
    final bone = _g.rootMotion?.bone ?? '';
    var n = 0;
    final motions = [
      for (final m in tree.motions)
        if (data.animations.where((a) => a.name == m.clip).firstOrNull
            case final clip? when m.tree == null)
          () {
            final speed = rootSpeedOf(data, clip, bone: bone) * m.speed.abs();
            if (speed <= 0) return m;
            n++;
            return m.copyWith(threshold: (speed * 1000).round() / 1000);
          }()
        else
          m,
    ];
    if (n > 0) {
      final current = machine.stateNamed(stateName);
      if (current?.blend != null) {
        updateState(
          stateName,
          current!.copyWith(blend: current.blend!.copyWith(motions: motions)),
        );
      }
    }
    return n;
  }

  /// The clips of the graph's atlas or model with their lengths in seconds,
  /// read as [readClipNames] reads the names; empty when there is no
  /// source or it cannot be read.
  Future<({List<String> names, Map<String, double> lengths})> readClips() =>
      readClipsOf(root, _g.atlasPath);

  /// The clips of the atlas or 3-D model at [source] (project-relative,
  /// under [root]) with their lengths in seconds, read away from the UI
  /// thread; empty when there is none or it cannot be read.
  static Future<({List<String> names, Map<String, double> lengths})>
  readClipsOf(String root, String source) async {
    const none = (names: <String>[], lengths: <String, double>{});
    final atlas = source.trim();
    if (atlas.isEmpty) return none;
    final file = PackageAssetPaths.of(root).absolute(atlas);
    final lower = atlas.toLowerCase();
    final model = lower.endsWith('.glb') || lower.endsWith('.gltf');
    try {
      return await Isolate.run(() {
        // A 3-D model's animations, for a graph that plays on its skeleton.
        if (model) {
          final bytes = _modelJson(file);
          final names = [
            for (final name in modelClipNamesOf(bytes))
              if (name.isNotEmpty) name,
          ];
          return (names: names, lengths: _modelLengths(bytes));
        }
        // A 2-D skeleton's own clips.
        if (Skeleton2DFile.isSkeleton(atlas)) {
          final skeleton = Skeleton2DFile.parse(File(file).readAsStringSync());
          return (
            names: skeleton.clips.keys.toList(),
            lengths: {
              for (final c in skeleton.clips.values) c.name: c.duration,
            },
          );
        }
        final json = jsonDecode(File(file).readAsStringSync());
        if (json is! Map<String, dynamic>) return none;
        final parsed = AtlasParser.detect(
          json,
          jsonPath: atlas,
        ).parse(json, '');
        final names = parsed.clipNames.toList();
        return (
          names: names,
          lengths: {
            for (final n in names) n: parsed.getClip(n)?.totalDuration ?? 0,
          },
        );
      });
    } catch (_) {
      return none;
    }
  }

  /// Each animation's length in the model whose JSON (a `.gltf`, or a
  /// `.glb`'s header and JSON chunk) is [bytes]: its last key's time, which
  /// glTF keeps as each key accessor's `max`.
  static Map<String, double> _modelLengths(Uint8List bytes) {
    final glb =
        bytes.length >= 20 &&
        bytes[0] == 0x67 &&
        bytes[1] == 0x6C &&
        bytes[2] == 0x54 &&
        bytes[3] == 0x46;
    final text = glb
        ? utf8.decode(bytes.sublist(20), allowMalformed: true)
        : utf8.decode(bytes, allowMalformed: true);
    final json = jsonDecode(text.replaceAll('\u0000', '').trimRight());
    if (json is! Map) return const {};
    final accessors = (json['accessors'] as List?) ?? const [];
    final out = <String, double>{};
    for (final a in (json['animations'] as List?) ?? const []) {
      if (a is! Map) continue;
      final name = a['name'] as String? ?? '';
      var length = 0.0;
      for (final s in (a['samplers'] as List?) ?? const []) {
        if (s is! Map) continue;
        final input = s['input'];
        if (input is! int || input >= accessors.length) continue;
        final max = (accessors[input] as Map?)?['max'];
        if (max is List && max.isNotEmpty && max.first is num) {
          final t = (max.first as num).toDouble();
          if (t > length) length = t;
        }
      }
      if (name.isNotEmpty) out[name] = length;
    }
    return out;
  }

  /// What of the model at [path] [modelClipNamesOf] needs: a `.gltf` whole,
  /// but of a `.glb` only its header and JSON chunk — not the meshes and
  /// textures after them, which can be most of the file.
  static Uint8List _modelJson(String path) {
    final raf = File(path).openSync();
    try {
      final head = raf.readSync(20);
      final isGlb =
          head.length >= 20 &&
          head[0] == 0x67 &&
          head[1] == 0x6C &&
          head[2] == 0x54 &&
          head[3] == 0x46;
      if (!isGlb) {
        raf.setPositionSync(0);
        return raf.readSync(raf.lengthSync());
      }
      final length = ByteData.sublistView(head).getUint32(12, Endian.little);
      return (BytesBuilder(copy: false)
            ..add(head)
            ..add(raf.readSync(length)))
          .toBytes();
    } finally {
      raf.closeSync();
    }
  }

  /// What is wrong with the states' clips, in words an author can act on:
  /// each state, in every layer and machine, that plays a clip [clips] does
  /// not have. Empty while [clips] is — no source, or one not read yet —
  /// since then nothing is known to be missing.
  List<String> clipProblems() {
    final have = clips.value.toSet();
    if (have.isEmpty) return const [];
    final out = <String>[];
    for (final l in _g.allLayers) {
      final layer = identical(l.machine, _g.base) ? '' : '${l.name}: ';
      for (final s in l.machine.allStates) {
        if (s.state.empty) continue;
        if (s.state.blend == null) {
          if (!have.contains(s.state.clipName)) {
            out.add(
              '${layer}State "${s.path}" plays "${s.state.clipName}", which '
              'the clip source does not have.',
            );
          }
          continue;
        }
        for (final clip in s.state.blend!.clips) {
          if (!have.contains(clip)) {
            out.add(
              '${layer}State "${s.path}" blends "$clip", which the clip '
              'source does not have.',
            );
          }
        }
      }
    }
    return out;
  }

  // ── Files ────────────────────────────────────────────────────────────────

  /// Why the animator does not write [key] — a path that leaves the
  /// project, or a package's file in pub's shared cache, which every
  /// project reads — or null when it does.
  String? whyNotWritable(String key) {
    if (!ProjectFiles.isContained(key)) {
      return '$key is outside the project, so the animator does not write '
          'it: copy it into the project to change it.';
    }
    if (!PackageAssetPaths.of(root).isWritable(key)) {
      return "$key is in pub's shared cache, which is read-only: copy it "
          'into the project to change it.';
    }
    return null;
  }

  /// Saves the graph to [to] (or where it already lives), whole or not at
  /// all, and returns the path.
  ///
  /// Throws, writing nothing, where the animator does not write
  /// ([whyNotWritable]: a [FileSystemException]), or when the graph holds
  /// a number a file cannot ([nonFiniteField]: a [FormatException] naming
  /// the field). One save at a time: one asked for while another is being
  /// written waits for it.
  Future<String> save({String? to}) async {
    while (_saving != null) {
      try {
        await _saving;
      } catch (_) {
        // That save's caller hears of its failure; this one goes on.
      }
    }
    final run = _save(to: to);
    _saving = run;
    try {
      return await run;
    } finally {
      if (identical(_saving, run)) _saving = null;
    }
  }

  Future<String>? _saving;

  Future<String> _save({String? to}) async {
    final target = to ?? path;
    if (target == null) {
      throw StateError('A new graph needs a path to save to.');
    }
    final why = whyNotWritable(target);
    if (why != null) throw FileSystemException(why, target);
    final current = graph.value;
    final bad = nonFiniteField(current);
    if (bad != null) {
      throw FormatException(
        '$bad, which a file cannot hold. Type a number there, then save.',
      );
    }
    // Whole or not at all: a failed save leaves the graph that was there.
    await ProjectFiles.writeString(
      PackageAssetPaths.of(root).absolute(target),
      current.encode(),
    );
    path = target;
    _saved = current;
    // Dirtiness is identity: tell listeners it changed without a new graph.
    graph.forceSet(graph.value);
    say('Saved ${target.split('/').last}');
    return target;
  }

  /// Opens the `.animator.json` at [path] — a package's (`packages/<name>/…`)
  /// read from where that package is — and starts reading its clips. One
  /// the animator would not write back ([whyNotWritable]) says so.
  static Future<AnimatorGraphSession> open(
    String path, {
    String? root,
    AnimatorBindings? bindings,
    AnimatorBehaviours? behaviours,
  }) async {
    final base = (root ?? Directory.current.path).replaceAll('\\', '/');
    final session = AnimatorGraphSession(
      AnimatorGraph.parse(
        await PackageAssetPaths.of(base).file(path).readAsString(),
      ),
      path: path,
      root: base,
      bindings: bindings,
      behaviours: behaviours,
    );
    final readOnly = session.whyNotWritable(path);
    if (readOnly != null) session.say(readOnly);
    return session;
  }

  /// Lets go of the signals.
  void dispose() {
    _disposed = true;
    _clipsTicket++;
    graph.dispose();
    selection.dispose();
    message.dispose();
    clips.dispose();
    clipLengths.dispose();
    maskFiles.dispose();
    externalClips.dispose();
  }
}
