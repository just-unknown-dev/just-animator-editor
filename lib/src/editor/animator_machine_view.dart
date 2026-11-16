import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_editor_core/graph.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:meta/meta.dart' show internal;

import '../session/session.dart';
import 'animator_fields.dart';

/// A clip dragged from the clips list onto the canvas: a state that plays
/// it.
@internal
class AnimatorClipDrag {
  /// [clip], dragged.
  const AnimatorClipDrag(this.clip);

  /// The clip's name.
  final String clip;
}

/// A transition's link on the canvas: the first of those between its ends.
@internal
class AnimatorTransitionLink {
  /// The transition at [index] of the machine shown.
  const AnimatorTransitionLink(this.index);

  /// Its index.
  final int index;

  @override
  bool operator ==(Object other) =>
      other is AnimatorTransitionLink && other.index == index;

  @override
  int get hashCode => index.hashCode;
}

/// An entry transition's link on the canvas.
@internal
class AnimatorEntryLink {
  /// The entry transition at [index]; -1 for the default entry.
  const AnimatorEntryLink(this.index);

  /// Its index; -1 for the default entry.
  final int index;

  @override
  bool operator ==(Object other) =>
      other is AnimatorEntryLink && other.index == index;

  @override
  int get hashCode => index.hashCode;
}

/// A comment on the canvas.
@internal
class AnimatorCommentId {
  /// The comment at [index].
  const AnimatorCommentId(this.index);

  /// Its index.
  final int index;

  @override
  bool operator ==(Object other) =>
      other is AnimatorCommentId && other.index == index;

  @override
  int get hashCode => index.hashCode;
}

/// What a running animator — a game's, or the Simulate pane's — is doing
/// in one layer, as the canvas lights it: the state it is in, how far
/// through it, how far a crossfade into it is, and a blend's shares.
@internal
@immutable
class AnimatorLiveLight {
  const AnimatorLiveLight(
    this.path, {
    this.crossfade,
    this.progress = 1,
    this.weights = const [],
  });

  /// [layer] as it is after its last step; null before it has entered a
  /// state.
  static AnimatorLiveLight? of(AnimatorLayerOutput layer) {
    if (layer.path.isEmpty) return null;
    final p = layer.progress;
    return AnimatorLiveLight(
      layer.path,
      crossfade: layer.transitionProgress,
      progress: layer.loop ? p - p.floorToDouble() : p.clamp(0.0, 1.0),
      weights: layer.isBlend
          ? [for (final leaf in layer.leaves) leaf.weight]
          : const [],
    );
  }

  /// The state's path, in its layer.
  final String path;

  /// How far a crossfade into it is, 0–1; null when none is.
  final double? crossfade;

  /// How far through one pass of it, 0–1.
  final double progress;

  /// A blend tree's clips' shares, in its fixed order; empty for a clip.
  final List<double> weights;
}

/// The machine the session shows, as a graph drawn Unreal's Blueprint way:
/// its states, sub-machines, conduits and aliases as nodes with a title bar
/// in their kind's colour and rows of what they hold; Entry, Any State and
/// Exit standing at the left; its transitions as wires from out pins to in
/// pins; its comments as boxes behind. Built on the editor's
/// [GraphCanvas]: see it for the gestures and keys.
@internal
class AnimatorMachineView extends StatefulWidget {
  /// The view of [session]'s machine; [light] is what a running animator
  /// is doing in the layer shown, lit.
  const AnimatorMachineView({
    super.key,
    required this.session,
    this.light,
    this.toast,
    this.clips = const [],
  });

  /// What is edited.
  final AnimatorGraphSession session;

  /// What a running animator is doing in the layer shown; null when none
  /// is running.
  final AnimatorLiveLight? light;

  /// The path [light] is in; null when none is running.
  String? get live => light?.path;

  /// A message shown over the foot of the canvas for a moment.
  final String? toast;

  /// The clips the graph's source offers, for the menus.
  final List<String> clips;

  /// A node's width.
  static const double nodeWidth = 176;

  /// A node's title bar's height.
  static const double titleHeight = 26;

  /// A row's height, under the title.
  static const double rowHeight = 20;

  /// The room above a node's first row.
  static const double rowTop = 5;

  /// The room below a node's last row.
  static const double rowBottom = 7;

  /// A state's or a sub-machine's size: a title and two rows.
  static const Size nodeSize = Size(
    nodeWidth,
    titleHeight + rowTop + 2 * rowHeight + rowBottom,
  );

  /// A conduit's or an alias's size: a title and a row.
  static const Size smallNodeSize = Size(
    nodeWidth,
    titleHeight + rowTop + rowHeight + rowBottom,
  );

  /// Entry's, Any State's and Exit's size: a title, and a row for the pin.
  static const Size fixedSize = Size(
    128,
    titleHeight + rowTop + rowHeight + rowBottom,
  );

  /// How far down a node its pins are: its first row's middle.
  static const double pinY = titleHeight + rowTop + rowHeight / 2;

  /// How far in from its side a node's pin is.
  static const double pinInset = 12;

  /// A pin's size.
  static const double pinSize = 9;

  /// Where Entry sits — unless the machine's nodes reach that far left:
  /// then Entry, Any State and Exit stand left of them
  /// ([AnimatorMachineViewState.rectOf]).
  static const Offset entryAt = Offset(16, 24);

  /// Where Any State sits, under Entry.
  static const Offset anyAt = Offset(16, 104);

  /// Where Exit sits, under Any State.
  static const Offset exitAt = Offset(16, 184);

  /// The room kept between Entry, Any State and Exit and the nodes right
  /// of them.
  static const double fixedGap = 64;

  @override
  State<AnimatorMachineView> createState() => AnimatorMachineViewState();
}

/// The view's state: the pan and zoom, and the canvas.
@internal
class AnimatorMachineViewState extends State<AnimatorMachineView> {
  /// Where the canvas looks.
  final GraphViewController view = GraphViewController(
    pan: const Offset(40, 30),
  );
  final GlobalKey<GraphCanvasState> _canvas = GlobalKey();
  Offset _menuAt = Offset.zero;

  /// The layer and machine last framed: a machine is framed once, when it
  /// is first shown with something in it.
  String? _framed;

  static const String _entry = AnimatorGraphSession.entryNode;
  static const String _any = AnimatorTransition.anyState;
  static const String _exit = AnimatorGraphSelection.exitNode;

  /// Gives up a transition being drawn; false when none was.
  bool cancelLink() {
    final canvas = _canvas.currentState;
    if (canvas?.linkingFrom == null) return false;
    canvas!.cancelLink();
    return true;
  }

  /// Frames everything.
  void frameAll() => _canvas.currentState?.frame();

  @override
  void dispose() {
    view.dispose();
    super.dispose();
  }

  /// Where [node] of [m] sits, in graph coordinates.
  static Rect rectOf(AnimatorMachine m, String node) {
    if (node == _entry || node == _any || node == _exit) {
      final at = switch (node) {
        _entry => AnimatorMachineView.entryAt,
        _any => AnimatorMachineView.anyAt,
        _ => AnimatorMachineView.exitAt,
      };
      return Offset(_fixedX(m), at.dy) & AnimatorMachineView.fixedSize;
    }
    final at = AnimatorGraphEdits.nodePosition(m, node) ?? (0.0, 0.0);
    final small = switch (m.kindOf(node)) {
      AnimatorNodeKind.conduit || AnimatorNodeKind.alias => true,
      _ => false,
    };
    return Offset(at.$1, at.$2) &
        (small
            ? AnimatorMachineView.smallNodeSize
            : AnimatorMachineView.nodeSize);
  }

  /// How far left Entry, Any State and Exit stand in [m]: where they
  /// always have, unless a node is that far left — a graph made with its
  /// first state at 0 — then clear of it, so none hides under another.
  static double _fixedX(AnimatorMachine m) {
    var left = double.infinity;
    for (final name in [
      for (final st in m.states) st.name,
      for (final sub in m.machines) sub.name,
      for (final c in m.conduits) c.name,
      for (final a in m.aliases) a.name,
    ]) {
      final at = AnimatorGraphEdits.nodePosition(m, name);
      if (at != null && at.$1 < left) left = at.$1;
    }
    final home = AnimatorMachineView.entryAt.dx;
    if (left == double.infinity) return home;
    return math.min(
      home,
      left - AnimatorMachineView.fixedSize.width - AnimatorMachineView.fixedGap,
    );
  }

  /// Frames [m] the first time it is shown with nodes in it — a graph
  /// opened, a layer or a sub-machine gone into — after this frame, once
  /// the canvas knows its size. An empty one is left where it is, so the
  /// view doesn't jump at the first state made in it.
  void _frameWhenNew(AnimatorGraphSession s, AnimatorMachine m) {
    final at = s.focus.value;
    final key = '${at.layer}|${at.machine}';
    if (_framed == key) return;
    _framed = key;
    final empty =
        m.states.isEmpty &&
        m.machines.isEmpty &&
        m.conduits.isEmpty &&
        m.aliases.isEmpty;
    if (empty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) frameAll();
    });
  }

  /// The node of the machine shown a reference leads to: a name of its own,
  /// or the first of a path into a sub-machine.
  static String _head(String ref) {
    final cut = ref.indexOf(AnimatorMachine.separator);
    return cut < 0 ? ref : ref.substring(0, cut);
  }

  /// The live path, as a node of the machine shown: the state itself, or
  /// the sub-machine it is in. Null when it is not in this machine.
  String? _liveNode(AnimatorGraphSession s) {
    final live = widget.live;
    if (live == null) return null;
    final at = s.focus.value.machine;
    final inside = at.isEmpty
        ? live
        : (live.startsWith('$at/') ? live.substring(at.length + 1) : null);
    if (inside == null) return null;
    final m = s.machine;
    if (m.kindOf(inside) != null) return inside;
    final head = _head(inside);
    return m.kindOf(head) != null ? head : null;
  }

  Set<Object> _selectionIds(AnimatorGraphSession s, AnimatorMachine m) => {
    for (final p in s.picked)
      if (p.isNode)
        p.state!
      else if (p.isTransition)
        // The link stands for every transition of its pair: the first's.
        if (AnimatorGraphSelection.transition(
              p.from!,
              p.to!,
            ).transitionInMachine(m)
            case final i?)
          AnimatorTransitionLink(i)
        else
          ...const <Object>[]
      else if (p.entry != null)
        AnimatorEntryLink(p.entry!)
      else if (p.comment != null)
        AnimatorCommentId(p.comment!),
  };

  AnimatorGraphSelection? _selectionOf(Object id, AnimatorMachine m) {
    if (id is String) {
      if (id == _entry || id == _any || id == _exit) return null;
      return AnimatorGraphSelection.state(id);
    }
    if (id is AnimatorTransitionLink && id.index < m.transitions.length) {
      return AnimatorGraphSelection.of(m.transitions[id.index]);
    }
    if (id is AnimatorEntryLink) {
      return id.index < 0
          ? null
          : AnimatorGraphSelection.entryTransition(id.index);
    }
    if (id is AnimatorCommentId) {
      return AnimatorGraphSelection.comment(id.index);
    }
    return null;
  }

  void _onSelect(AnimatorGraphSession s, Set<Object> ids, bool additive) {
    final m = s.machine;
    final picked = [for (final id in ids) ?_selectionOf(id, m)];
    if (!additive) {
      if (picked.isEmpty) {
        s.select(null);
      } else if (picked.length == 1) {
        s.select(picked.single);
      } else {
        s.selectAll(picked);
      }
      return;
    }
    for (final p in picked) {
      s.select(p, additive: true);
    }
  }

  // ── Menus ────────────────────────────────────────────────────────────────

  Future<void> _menu(
    AnimatorGraphSession s,
    Offset graph,
    Offset global,
    Object? hit,
  ) async {
    _menuAt = graph;
    final m = s.machine;
    final items = <PopupMenuEntry<VoidCallback>>[];
    void item(
      VoidCallback run,
      String label,
      IconData icon, {
      bool enabled = true,
    }) => items.add(editorMenuItem(run, label, icon: icon, enabled: enabled));

    if (hit is String && hit != _entry && hit != _any && hit != _exit) {
      if (!s.picked.contains(AnimatorGraphSelection.state(hit))) {
        s.select(AnimatorGraphSelection.state(hit));
      }
      final kind = m.kindOf(hit);
      if (kind == AnimatorNodeKind.machine) {
        item(() => s.enterMachine(hit), 'Open', Icons.subdirectory_arrow_right);
      }
      item(
        () => _canvas.currentState?.beginLink(hit),
        'Make transition',
        Icons.arrow_right_alt,
      );
      if (kind == AnimatorNodeKind.state || kind == AnimatorNodeKind.machine) {
        item(
          () => s.setEntry(hit),
          'Set as the entry',
          Icons.login_rounded,
          enabled: m.entry != hit,
        );
      }
      item(() => _rename(s, hit), 'Rename…', Icons.drive_file_rename_outline);
      items.add(editorMenuDivider());
      item(_copy, 'Copy', Icons.copy_rounded);
      item(
        () => s.duplicateSelection(),
        'Duplicate',
        Icons.control_point_duplicate,
      );
      item(() => s.deleteSelection(), 'Delete', Icons.delete_outline);
    } else if (hit is String) {
      if (hit != _exit) {
        item(
          () => _canvas.currentState?.beginLink(hit),
          hit == _entry ? 'Choose where it starts' : 'Make transition',
          Icons.arrow_right_alt,
        );
      }
    } else if (hit is AnimatorTransitionLink) {
      final t = m.transitions[hit.index];
      s.select(AnimatorGraphSelection.of(t));
      item(
        () => s.updateTransition(hit.index, t.copyWith(mute: !t.mute)),
        t.mute ? 'Unmute' : 'Mute',
        t.mute ? Icons.volume_up_outlined : Icons.volume_off_outlined,
      );
      item(
        () => s.updateTransition(hit.index, t.copyWith(solo: !t.solo)),
        t.solo ? 'Not solo' : 'Solo',
        Icons.filter_center_focus,
      );
      items.add(editorMenuDivider());
      item(() => s.removeTransition(hit.index), 'Delete', Icons.delete_outline);
    } else if (hit is AnimatorEntryLink && hit.index >= 0) {
      item(
        () => s.removeEntryTransition(hit.index),
        'Delete',
        Icons.delete_outline,
      );
    } else if (hit is AnimatorCommentId) {
      item(() => _editComment(s, hit.index), 'Edit text…', Icons.edit_note);
      item(
        () => s.removeNodes(const {}, comments: {hit.index}),
        'Delete',
        Icons.delete_outline,
      );
    } else {
      final x = graph.dx - AnimatorMachineView.nodeSize.width / 2;
      final y = graph.dy - AnimatorMachineView.nodeSize.height / 2;
      item(() => s.addState(x, y), 'Add state', Icons.crop_square_rounded);
      item(
        () => s.addState(x, y, empty: true),
        'Add empty state',
        Icons.check_box_outline_blank,
      );
      item(
        () {
          final name = s.addState(x, y);
          final st = s.machine.stateNamed(name);
          if (st != null) s.addBlendTree(st);
        },
        'Add blend tree',
        Icons.blur_linear,
      );
      for (final clip in widget.clips.take(12)) {
        item(
          () => s.addState(x, y, clip: clip),
          'State playing "$clip"',
          Icons.movie_outlined,
        );
      }
      items.add(editorMenuDivider());
      item(() => s.addMachine(x, y), 'Add sub-machine', Icons.layers_outlined);
      item(() => s.addConduit(x, y), 'Add conduit', Icons.call_split_rounded);
      item(() => s.addAlias(x, y), 'Add alias', Icons.alt_route_rounded);
      item(
        () => s.addComment(graph.dx, graph.dy),
        'Add comment',
        Icons.sticky_note_2_outlined,
      );
      items.add(editorMenuDivider());
      item(_paste, 'Paste', Icons.content_paste_rounded);
      item(frameAll, 'Frame all  (A)', Icons.fit_screen_outlined);
    }
    if (items.isEmpty) return;
    final chosen = await showEditorMenu<VoidCallback>(context, global, items);
    chosen?.call();
  }

  Future<void> _rename(AnimatorGraphSession s, String node) async {
    final name = await showEditorPrompt(
      context,
      title: 'Rename "$node"',
      initial: node,
      actionLabel: 'Rename',
      validate: (text) => AnimatorGraphSession.isReservedStateName(text.trim())
          ? 'A name of its own, without "/" or "*".'
          : null,
    );
    if (name == null || name.trim() == node) return;
    s.renameNode(node, name.trim());
  }

  Future<void> _editComment(AnimatorGraphSession s, int index) async {
    final comment = s.machine.comments[index];
    final text = await showEditorPrompt(
      context,
      title: 'Comment',
      initial: comment.text,
      actionLabel: 'Keep',
      allowEmpty: true,
    );
    if (text == null) return;
    s.updateComment(index, comment.copyWith(text: text));
  }

  void _copy() {
    final text = widget.session.copySelection();
    _clipboard = text;
    Clipboard.setData(ClipboardData(text: text));
    widget.session.say('Copied.');
  }

  /// What was copied last, for a paste when the system's clipboard can't be
  /// read (a test).
  static String? _clipboard;

  Future<void> _paste([Offset? at]) async {
    final where = at ?? _menuAt;
    var text = _clipboard;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (data?.text != null) text = data!.text;
    } catch (_) {
      // No clipboard: the last copy made here.
    }
    if (text == null) return;
    final n = widget.session.paste(text, where.dx, where.dy);
    if (n == 0) widget.session.say('Nothing to paste: copy some nodes first.');
  }

  // ── Building ─────────────────────────────────────────────────────────────

  /// Why [st] shows a warning: a clip the source does not have. Null when
  /// it is fine, or when the source's clips are not known.
  String? _missing(AnimatorState st) {
    final clips = widget.clips;
    if (clips.isEmpty || st.empty) return null;
    final tree = st.blend;
    if (tree == null) {
      return clips.contains(st.clipName)
          ? null
          : '"${st.clipName}" is not among the clip source\'s clips.';
    }
    final lost = [
      for (final c in tree.clips)
        if (!clips.contains(c)) c,
    ];
    return lost.isEmpty
        ? null
        : 'Blends ${lost.map((c) => '"$c"').join(', ')}, which the clip '
              'source does not have.';
  }

  /// What a state's node shows under its title: what it plays — a clip,
  /// or a blend and its motions — and how fast, with whether it loops.
  List<_Row> _stateRows(AnimatorState st) {
    if (st.empty) {
      return const [
        _Row('Clip', 'none', muted: true),
        _Row('Speed', '—', muted: true),
      ];
    }
    final wrong = _missing(st) != null;
    final loops = switch (st.loop) {
      true => Icons.repeat_rounded,
      false => Icons.trending_flat_rounded,
      null => null,
    };
    final speed = st.speedParam.isEmpty
        ? '×${_trim(st.speed)}'
        : '×${_trim(st.speed)} · ${st.speedParam}';
    final tree = st.blend;
    if (tree != null) {
      return [
        _Row('Blend', _blendOf(tree), warning: wrong),
        _Row('Motions', '${tree.motions.length}  ·  $speed', trailing: loops),
      ];
    }
    return [
      _Row('Clip', st.clipName, warning: wrong),
      _Row(
        'Speed',
        speed,
        muted: st.speed == 1 && st.speedParam.isEmpty,
        trailing: loops,
      ),
    ];
  }

  /// A blend tree in a few words: how it blends, over what.
  static String _blendOf(AnimatorBlendTree t) {
    if (t.mode == AnimatorBlendMode.direct) return 'Direct';
    final x = t.parameter.isEmpty ? '?' : t.parameter;
    if (!t.isTwoD) return '1D · $x';
    final y = t.parameterY.isEmpty ? '?' : t.parameterY;
    return '2D · $x, $y';
  }

  /// A conduit's row: where it leads.
  static _Row _conduitRow(AnimatorMachine m, String name) {
    final to = [
      for (final t in m.transitions)
        if (t.from == name) t.toExit ? 'Exit' : t.to,
    ];
    return _Row(
      'Then',
      to.isEmpty ? 'nowhere yet' : to.join(', '),
      muted: to.isEmpty,
    );
  }

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final m = s.machine;
    _frameWhenNew(s, m);
    final liveNode = _liveNode(s);
    final picked = _selectionIds(s, m);
    final known = <String>{
      _entry,
      _any,
      _exit,
      for (final st in m.states) st.name,
      for (final sub in m.machines) sub.name,
      for (final c in m.conduits) c.name,
      for (final a in m.aliases) a.name,
    };
    // One link a pair of ends, standing for every transition between them.
    final firstOf = <(String, String), int>{};
    final counts = <(String, String), int>{};
    for (var i = 0; i < m.transitions.length; i++) {
      final t = m.transitions[i];
      final key = (t.from, t.toExit ? _exit : _head(t.to));
      firstOf.putIfAbsent(key, () => i);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final links = <GraphLink>[
      if (m.entryName.isNotEmpty && known.contains(_head(m.entryName)))
        GraphLink(
          id: const AnimatorEntryLink(-1),
          from: _entry,
          to: _head(m.entryName),
          color: AnimatorColors.entryState,
          style: GraphLinkStyle.curved,
        ),
      for (var i = 0; i < m.entryTransitions.length; i++)
        if (known.contains(_head(m.entryTransitions[i].to)))
          GraphLink(
            id: AnimatorEntryLink(i),
            from: _entry,
            to: _head(m.entryTransitions[i].to),
            color: AnimatorColors.entry,
            style: GraphLinkStyle.curved,
          ),
      for (final MapEntry(key: key, value: i) in firstOf.entries)
        if (known.contains(key.$1) && known.contains(key.$2))
          GraphLink(
            id: AnimatorTransitionLink(i),
            from: key.$1,
            to: key.$2,
            count: counts[key]!,
            dashed: m.transitions[i].mute,
            color: m.transitions[i].solo ? AnimatorColors.solo : null,
            progress: liveNode == key.$2 ? widget.light?.crossfade : null,
            style: GraphLinkStyle.curved,
          ),
    ];
    final linkedOut = {for (final l in links) l.from};
    final linkedIn = {for (final l in links) l.to};
    // A node at its place, with its pins where its widget draws them.
    GraphNode node(_BlueprintNode child, {bool movable = true}) {
      final rect = rectOf(m, child.id);
      return GraphNode(
        id: child.id,
        rect: rect,
        movable: movable,
        inPin: child.inPin
            ? const Offset(
                AnimatorMachineView.pinInset,
                AnimatorMachineView.pinY,
              )
            : null,
        outPin: child.outPin
            ? Offset(
                rect.width - AnimatorMachineView.pinInset,
                AnimatorMachineView.pinY,
              )
            : null,
        child: child,
      );
    }

    final nodes = <GraphNode>[
      node(
        _BlueprintNode(
          id: _entry,
          title: 'Entry',
          icon: Icons.login_rounded,
          color: AnimatorColors.entry,
          rows: const [_Row.blank()],
          inPin: false,
          outLinked: linkedOut.contains(_entry),
        ),
        movable: false,
      ),
      node(
        _BlueprintNode(
          id: _any,
          title: 'Any State',
          icon: Icons.all_inclusive_rounded,
          color: AnimatorColors.any,
          rows: const [_Row.blank()],
          inPin: false,
          outLinked: linkedOut.contains(_any),
        ),
        movable: false,
      ),
      node(
        _BlueprintNode(
          id: _exit,
          title: 'Exit',
          icon: Icons.logout_rounded,
          color: AnimatorColors.exit,
          rows: const [_Row.blank()],
          outPin: false,
          inLinked: linkedIn.contains(_exit),
        ),
        movable: false,
      ),
      for (final st in m.states)
        node(
          _BlueprintNode(
            id: st.name,
            title: st.name,
            icon: st.empty
                ? Icons.crop_square_rounded
                : st.blend != null
                ? Icons.blur_linear
                : Icons.play_arrow_rounded,
            color: m.entryName == st.name
                ? AnimatorColors.entryState
                : st.empty
                ? EditorTheme.textMuted
                : st.blend != null
                ? AnimatorColors.blend
                : AnimatorColors.state,
            rows: _stateRows(st),
            inLinked: linkedIn.contains(st.name),
            outLinked: linkedOut.contains(st.name),
            warning: _missing(st),
            selected: picked.contains(st.name),
            live: liveNode == st.name,
            liveProgress: liveNode == st.name ? widget.light?.progress : null,
            liveWeights: liveNode == st.name
                ? widget.light?.weights ?? const []
                : const [],
            dim: st.empty,
          ),
        ),
      for (final sub in m.machines)
        node(
          _BlueprintNode(
            id: sub.name,
            title: sub.name,
            icon: Icons.layers_outlined,
            color: m.entryName == sub.name
                ? AnimatorColors.entryState
                : AnimatorColors.machine,
            rows: [
              _Row('States', '${sub.allStates.length}'),
              _Row(
                'Starts',
                sub.entryName.isEmpty ? 'nowhere yet' : sub.entryName,
                muted: sub.entryName.isEmpty,
              ),
            ],
            inLinked: linkedIn.contains(sub.name),
            outLinked: linkedOut.contains(sub.name),
            stacked: true,
            selected: picked.contains(sub.name),
            live: liveNode == sub.name,
          ),
        ),
      for (final c in m.conduits)
        node(
          _BlueprintNode(
            id: c.name,
            title: c.name,
            icon: Icons.call_split_rounded,
            color: AnimatorColors.conduit,
            rows: [_conduitRow(m, c.name)],
            inLinked: linkedIn.contains(c.name),
            outLinked: linkedOut.contains(c.name),
            selected: picked.contains(c.name),
          ),
        ),
      for (final a in m.aliases)
        node(
          _BlueprintNode(
            id: a.name,
            title: a.name,
            icon: Icons.alt_route_rounded,
            color: AnimatorColors.any,
            rows: [
              _Row(
                'Of',
                a.all
                    ? 'every state'
                    : a.states.isEmpty
                    ? 'no states yet'
                    : a.states.join(', '),
                muted: !a.all && a.states.isEmpty,
              ),
            ],
            inLinked: linkedIn.contains(a.name),
            outLinked: linkedOut.contains(a.name),
            dashed: true,
            selected: picked.contains(a.name),
          ),
        ),
    ];
    final comments = [
      for (var i = 0; i < m.comments.length; i++)
        GraphComment(
          id: AnimatorCommentId(i),
          rect: Rect.fromLTWH(
            m.comments[i].x,
            m.comments[i].y,
            m.comments[i].width,
            m.comments[i].height,
          ),
          text: m.comments[i].text,
          color: m.comments[i].color == null
              ? null
              : Color(m.comments[i].color!),
        ),
    ];
    final at = s.focus.value;
    final crumbs = [s.layer.name, ...at.path];
    final toast = widget.toast;
    final empty = nodes.length == 3;
    return DragTarget<AnimatorClipDrag>(
      onAcceptWithDetails: (d) {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null) return;
        final local = view.toGraph(box.globalToLocal(d.offset));
        s.addState(local.dx, local.dy, clip: d.data.clip);
      },
      builder: (context, candidates, _) => Stack(
        children: [
          Positioned.fill(
            child: GraphCanvas(
              key: _canvas,
              controller: view,
              gridSpacing: 16,
              gridMajorEvery: 8,
              nodes: nodes,
              links: links,
              comments: comments,
              selection: picked,
              onSelect: (ids, {required additive}) =>
                  _onSelect(s, ids, additive),
              onMoveNodes: (ids, delta, {required done}) => s.moveNodes(
                {
                  for (final id in ids)
                    if (id is String &&
                        id != _entry &&
                        id != _any &&
                        id != _exit)
                      id,
                },
                delta.dx,
                delta.dy,
                commit: done,
              ),
              onMoveComment: (id, delta, {required done}) {
                if (id is! AnimatorCommentId) return;
                s.moveNodes(
                  const {},
                  delta.dx,
                  delta.dy,
                  comments: {id.index},
                  commit: done,
                );
              },
              canLinkFrom: (id) => id != _exit,
              onLink: (from, to) => s.link(from as String, to as String),
              onContextMenu: (graph, global, hit) =>
                  _menu(s, graph, global, hit),
              onDoubleTap: (graph, hit) {
                if (hit == null) {
                  s.addState(
                    graph.dx - AnimatorMachineView.nodeSize.width / 2,
                    graph.dy - AnimatorMachineView.nodeSize.height / 2,
                  );
                } else if (hit is String && m.machineNamed(hit) != null) {
                  s.enterMachine(hit);
                } else if (hit is AnimatorCommentId) {
                  _editComment(s, hit.index);
                }
              },
              onDelete: s.deleteSelection,
              onCopy: _copy,
              onPaste: (graph) => _paste(graph),
              onDuplicate: s.duplicateSelection,
            ),
          ),
          if (empty)
            const Positioned.fill(child: IgnorePointer(child: _EmptyHint())),
          Positioned(
            left: 10,
            top: 10,
            right: 200,
            child: Align(
              alignment: Alignment.topLeft,
              child: _Floating(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      s.layer.slot
                          ? Icons.movie_filter_outlined
                          : Icons.layers_outlined,
                      size: 13,
                      color: EditorTheme.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: GraphBreadcrumb(
                        crumbs: crumbs,
                        onTap: (i) => s.goTo(at.upTo(i)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            right: 10,
            top: 10,
            child: GraphViewControls(controller: view, onFrame: frameAll),
          ),
          const Positioned(
            right: 18,
            bottom: 8,
            child: IgnorePointer(child: _Watermark()),
          ),
          Positioned(
            right: 10,
            bottom: 10,
            child: GraphMinimap(
              controller: view,
              nodes: {for (final n in nodes) n.id: n.rect},
              highlighted: {?liveNode, ...picked},
              hideWhenAllVisible: true,
            ),
          ),
          const Positioned(
            left: 10,
            bottom: 10,
            right: 210,
            child: IgnorePointer(child: _Hints()),
          ),
          if (candidates.isNotEmpty)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: EditorTheme.accent.withValues(alpha: 0.04),
                    border: Border.all(color: EditorTheme.accent, width: 2),
                  ),
                ),
              ),
            ),
          if (toast != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 44,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: EditorTheme.panelRaised,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: EditorTheme.borderStrong),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x66000000),
                          blurRadius: 12,
                          offset: Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Text(toast, style: animatorBodyStyle),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A pill floating over the canvas: the breadcrumb.
class _Floating extends StatelessWidget {
  const _Floating({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    height: 30,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(
      color: EditorTheme.panelRaised.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(
        color: EditorTheme.textPrimary.withValues(alpha: 0.10),
      ),
      boxShadow: const [
        BoxShadow(
          color: Color(0x55000000),
          blurRadius: 10,
          offset: Offset(0, 2),
        ),
      ],
    ),
    child: child,
  );
}

/// What the mouse and keys do on the canvas, along its foot.
class _Hints extends StatelessWidget {
  const _Hints();

  @override
  Widget build(BuildContext context) {
    Widget hint(String keys, String what) => Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KeyCap(keys),
          const SizedBox(width: 5),
          Text(what, style: animatorLabelStyle),
        ],
      ),
    );
    return Align(
      alignment: Alignment.bottomLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.bottomLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            hint('Right-click', 'add'),
            hint('Double-click', 'new state · open a machine'),
            hint('Drag an out pin', 'transition'),
            hint('F', 'frame selection'),
            hint('A', 'frame all'),
          ],
        ),
      ),
    );
  }
}

/// What an empty machine says, in its middle.
class _EmptyHint extends StatelessWidget {
  const _EmptyHint();

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.account_tree_outlined,
          size: 28,
          color: EditorTheme.textMuted.withValues(alpha: 0.7),
        ),
        const SizedBox(height: 8),
        Text(
          'No states here yet',
          style: animatorBodyStyle.copyWith(
            color: EditorTheme.textSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Right-click or double-click to add one, or drag a clip in from '
          'the Clips tab.',
          style: animatorLabelStyle,
        ),
      ],
    ),
  );
}

/// The word in the canvas's corner that says what graph this is, faint,
/// Unreal's way.
class _Watermark extends StatelessWidget {
  const _Watermark();

  @override
  Widget build(BuildContext context) => Text(
    'ANIMATION',
    style: animatorBodyStyle.copyWith(
      fontSize: 30,
      fontWeight: FontWeight.w800,
      letterSpacing: 2,
      color: EditorTheme.textPrimary.withValues(alpha: 0.07),
    ),
  );
}

/// One row of a node, under its title: a name, and what it is in a box,
/// as an Unreal node shows a pin's value.
@immutable
class _Row {
  const _Row(
    this.label,
    this.value, {
    this.muted = false,
    this.warning = false,
    this.trailing,
  });

  /// A row with nothing in it: room for a pin.
  const _Row.blank() : this('', '');

  final String label;
  final String value;

  /// Whether the value is "nothing" — none set — and shown quieter.
  final bool muted;

  /// Whether the value is wrong: a clip the source lacks.
  final bool warning;

  /// A small icon after the value: whether it loops.
  final IconData? trailing;

  bool get blank => label.isEmpty && value.isEmpty;
}

/// A blend's shares, side by side: each clip in play gets its share of
/// the width, in turn lighter and darker.
class _WeightBar extends StatelessWidget {
  const _WeightBar(this.weights);

  final List<double> weights;

  @override
  Widget build(BuildContext context) {
    final total = weights.fold(0.0, (a, w) => a + w);
    if (total <= 0) return const SizedBox();
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: Row(
        children: [
          for (var i = 0; i < weights.length; i++)
            if (weights[i] > 0.001)
              Expanded(
                flex: math.max(1, (weights[i] / total * 1000).round()),
                child: ColoredBox(
                  color: i.isEven
                      ? const Color(0xFFE6C27D)
                      : const Color(0xFFB08A4A),
                ),
              ),
        ],
      ),
    );
  }
}

/// A node drawn as an Unreal Blueprint node: a title bar in its kind's
/// colour, with its icon and name; under it, rows of what it holds; an in
/// pin at the left of the first row and an out pin at the right. Drag from
/// the out pin — anywhere down the node's right rim — to start a
/// transition. Ringed in the accent while selected; lit green while a
/// running animator is in it, with how far through.
class _BlueprintNode extends StatelessWidget {
  const _BlueprintNode({
    required this.id,
    required this.title,
    required this.icon,
    required this.color,
    this.rows = const [],
    this.inPin = true,
    this.outPin = true,
    this.inLinked = false,
    this.outLinked = false,
    this.warning,
    this.selected = false,
    this.live = false,
    this.liveProgress,
    this.liveWeights = const [],
    this.stacked = false,
    this.dashed = false,
    this.dim = false,
  });

  final String id;
  final String title;
  final IconData icon;

  /// Its kind's colour, for its title bar.
  final Color color;
  final List<_Row> rows;

  /// Whether it has an in pin, an out pin.
  final bool inPin, outPin;

  /// Whether a link comes into it, goes out of it: its pins filled.
  final bool inLinked, outLinked;

  /// What is wrong with it, shown as a warning; null when nothing is.
  final String? warning;
  final bool selected;
  final bool live;
  final double? liveProgress;
  final List<double> liveWeights;

  /// Whether it is a machine of its own: a second card behind it.
  final bool stacked;

  /// Whether its rim is drawn stronger: an alias, standing for others.
  final bool dashed;

  /// Whether it is quieter: a state that plays nothing.
  final bool dim;

  static const BorderRadius _radius = BorderRadius.all(Radius.circular(7));

  /// The title bar's icons, and how far in from the side: centred over
  /// the pins below.
  static const double _iconSize = 12;
  static const double _iconInset = AnimatorMachineView.pinInset - _iconSize / 2;

  @override
  Widget build(BuildContext context) {
    final edge = live
        ? AnimatorColors.live
        : selected
        ? EditorTheme.accent
        : warning != null
        ? EditorTheme.warning.withValues(alpha: 0.75)
        : EditorTheme.textPrimary.withValues(alpha: dashed ? 0.26 : 0.11);
    final bar = Color.lerp(color, const Color(0xFF000000), 0.3)!;
    final card = Container(
      decoration: BoxDecoration(
        color: EditorTheme.panelRaised.withValues(alpha: 0.94),
        borderRadius: _radius,
        boxShadow: [
          const BoxShadow(
            color: Color(0x80000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
          if (live || selected)
            BoxShadow(color: edge.withValues(alpha: 0.35), blurRadius: 14),
        ],
      ),
      // The rim drawn over the card, so the title bar sits under it.
      foregroundDecoration: BoxDecoration(
        borderRadius: _radius,
        border: Border.all(color: edge, width: live || selected ? 1.6 : 1),
      ),
      child: ClipRRect(
        borderRadius: _radius,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _title(bar),
            const SizedBox(height: AnimatorMachineView.rowTop),
            for (final row in rows)
              SizedBox(
                height: AnimatorMachineView.rowHeight,
                child: row.blank ? null : _RowView(row),
              ),
          ],
        ),
      ),
    );
    final pinColor = EditorTheme.textPrimary.withValues(alpha: 0.9);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (stacked)
          Positioned(
            left: 5,
            top: -5,
            right: -5,
            bottom: 5,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Color.lerp(
                  EditorTheme.panelRaised,
                  const Color(0xFF000000),
                  0.35,
                ),
                borderRadius: _radius,
                border: Border.all(
                  color: EditorTheme.textPrimary.withValues(alpha: 0.10),
                ),
              ),
            ),
          ),
        Positioned.fill(
          child: warning == null
              ? card
              : Tooltip(
                  message: warning,
                  waitDuration: const Duration(milliseconds: 400),
                  child: card,
                ),
        ),
        if (inPin)
          Positioned(
            left:
                AnimatorMachineView.pinInset - AnimatorMachineView.pinSize / 2,
            top: AnimatorMachineView.pinY - AnimatorMachineView.pinSize / 2,
            width: AnimatorMachineView.pinSize,
            height: AnimatorMachineView.pinSize,
            child: IgnorePointer(
              child: CustomPaint(
                painter: _ExecPin(color: pinColor, filled: inLinked),
              ),
            ),
          ),
        if (outPin)
          Positioned(
            right: 0,
            top: AnimatorMachineView.titleHeight,
            bottom: 0,
            width: AnimatorMachineView.pinInset * 2 + 2,
            child: _OutPin(id: id, linked: outLinked, color: pinColor),
          ),
        if (live && liveWeights.isNotEmpty)
          Positioned(
            left: 10,
            right: 10,
            bottom: 6,
            height: 2,
            child: _WeightBar(liveWeights),
          ),
        if (liveProgress != null || live)
          Positioned(
            left: 10,
            right: 10,
            bottom: 2,
            height: 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: liveProgress ?? 1,
                backgroundColor: EditorTheme.surfaceDarkest,
                color: AnimatorColors.live,
              ),
            ),
          ),
      ],
    );
  }

  /// The title bar: the kind's colour fading rightwards, a sheen along its
  /// top, the icon and the name in white.
  Widget _title(Color bar) => Container(
    height: AnimatorMachineView.titleHeight,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [bar.withValues(alpha: 0.96), bar.withValues(alpha: 0.30)],
      ),
      border: const Border(bottom: BorderSide(color: Color(0x59000000))),
    ),
    child: Stack(
      children: [
        const Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 1,
          child: ColoredBox(color: Color(0x24FFFFFF)),
        ),
        // The whole bar's height, so the icon and the name sit in its
        // middle; the icon over the pins' column, the name over the
        // labels'.
        Positioned.fill(
          child: Row(
            children: [
              const SizedBox(width: _iconInset),
              Icon(icon, size: _iconSize, color: const Color(0xEBFFFFFF)),
              const SizedBox(
                width: AnimatorMachineView.pinInset - _iconSize / 2,
              ),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: animatorBodyStyle.copyWith(
                    fontSize: EditorMetrics.fontBody + 1,
                    fontWeight: FontWeight.w700,
                    color: dim
                        ? const Color(0x99FFFFFF)
                        : const Color(0xF5FFFFFF),
                    fontStyle: dim ? FontStyle.italic : null,
                    shadows: const [
                      Shadow(
                        color: Color(0x99000000),
                        blurRadius: 2,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ),
              if (warning != null) ...[
                const SizedBox(width: 4),
                Icon(
                  Icons.warning_amber_rounded,
                  size: _iconSize,
                  color: EditorTheme.warning,
                ),
              ],
              const SizedBox(width: _iconInset),
            ],
          ),
        ),
      ],
    ),
  );
}

/// A row's look: its name, then its value in a dark box, between the
/// columns the pins stand in.
class _RowView extends StatelessWidget {
  const _RowView(this.row);

  final _Row row;

  @override
  Widget build(BuildContext context) {
    final valueColor = row.warning
        ? EditorTheme.warning
        : row.muted
        ? EditorTheme.textMuted
        : EditorTheme.textPrimary;
    return Row(
      children: [
        const SizedBox(width: AnimatorMachineView.pinInset * 2),
        SizedBox(
          width: 42,
          child: Text(
            row.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: animatorLabelStyle,
          ),
        ),
        Expanded(
          child: Container(
            height: 16,
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
              color: EditorTheme.surfaceDarker.withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(3),
              border: Border.all(
                color: EditorTheme.textPrimary.withValues(alpha: 0.06),
              ),
            ),
            child: Row(
              children: [
                if (row.warning) ...[
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 8,
                    color: EditorTheme.warning,
                  ),
                  const SizedBox(width: 3),
                ],
                Expanded(
                  child: Text(
                    row.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: animatorLabelStyle.copyWith(
                      color: valueColor,
                      fontStyle: row.muted ? FontStyle.italic : null,
                    ),
                  ),
                ),
                if (row.trailing != null) ...[
                  const SizedBox(width: 3),
                  Icon(row.trailing, size: 9, color: EditorTheme.textMuted),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: AnimatorMachineView.pinInset * 2),
      ],
    );
  }
}

/// A node's out pin, and the rim down its right side it stands in: press
/// it and drag to another node, or click it and then the node the
/// transition goes to. Lit while the pointer is over it.
class _OutPin extends StatefulWidget {
  const _OutPin({required this.id, required this.linked, required this.color});

  final String id;
  final bool linked;
  final Color color;

  @override
  State<_OutPin> createState() => _OutPinState();
}

class _OutPinState extends State<_OutPin> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    final canvas = GraphCanvasScope.maybeOf(context);
    final linking = canvas?.linkingFrom == widget.id;
    final lit = linking || _over;
    final pinTop =
        AnimatorMachineView.pinY -
        AnimatorMachineView.titleHeight -
        AnimatorMachineView.pinSize / 2;
    return Listener(
      onPointerDown: (_) => canvas?.beginLink(widget.id),
      child: Tooltip(
        message: 'Start a transition from here',
        waitDuration: const Duration(milliseconds: 600),
        child: MouseRegion(
          cursor: SystemMouseCursors.precise,
          onEnter: (_) => setState(() => _over = true),
          onExit: (_) => setState(() => _over = false),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: lit
                  ? EditorTheme.accent.withValues(alpha: 0.10)
                  : const Color(0x00000000),
              borderRadius: const BorderRadius.only(
                bottomRight: Radius.circular(7),
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  right:
                      AnimatorMachineView.pinInset -
                      AnimatorMachineView.pinSize / 2,
                  top: pinTop,
                  width: AnimatorMachineView.pinSize,
                  height: AnimatorMachineView.pinSize,
                  child: CustomPaint(
                    painter: _ExecPin(
                      color: lit ? EditorTheme.accent : widget.color,
                      filled: widget.linked || linking,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Unreal's execution pin: a pentagon pointing right, hollow until a
/// link is on it.
class _ExecPin extends CustomPainter {
  const _ExecPin({required this.color, required this.filled});

  final Color color;
  final bool filled;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(1, 1)
      ..lineTo(w * 0.5, 1)
      ..lineTo(w - 1, h / 2)
      ..lineTo(w * 0.5, h - 1)
      ..lineTo(1, h - 1)
      ..close();
    if (filled) canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_ExecPin old) =>
      old.color != color || old.filled != filled;
}
