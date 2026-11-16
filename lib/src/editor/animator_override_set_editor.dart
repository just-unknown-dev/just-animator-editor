import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_editor_core/just_editor_core.dart' show EditorKeys;
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_signals/just_signals.dart';

import '../preview/preview.dart';
import '../session/session.dart';
import 'animator_fields.dart';

/// An `.animoverride.json`: Unity's Animator Override Controller. One
/// graph's logic, other clips — every goblin running the hero's graph on
/// its own atlas. The graph's clips at the left, each with the clip played
/// in its place; the Simulate pane at the right, running the graph on the
/// set's clips.
class AnimatorOverrideSetEditor extends StatefulWidget {
  /// The editor, on the set at [path] — or a new one on [graphPath].
  const AnimatorOverrideSetEditor({
    super.key,
    this.path,
    this.graphPath = '',
    this.root,
    this.newSetFolder = 'assets/animators',
    this.onClose,
    this.onSaved,
    this.fullScreen,
    this.onToggleFullScreen,
    this.setCloseGuard,
    this.assetChanges,
  });

  /// Project-relative `.animoverride.json` to open; none starts a new set.
  final String? path;

  /// The graph a new set borrows the logic of.
  final String graphPath;

  /// The project root; the working directory when null.
  final String? root;

  /// Where a new set is saved the first time.
  final String newSetFolder;

  /// Closes the editor; null hides Close.
  final VoidCallback? onClose;

  /// Called after each save with where the set was written.
  final void Function(String path)? onSaved;

  /// Whether the host is showing this filling the editor.
  final ValueListenable<bool>? fullScreen;

  /// Switches between a dialog over the editor and filling it.
  final VoidCallback? onToggleFullScreen;

  /// Where to leave the question asked before something else opens over
  /// this one: whether the unsaved work may go.
  final void Function(Future<bool> Function()? guard)? setCloseGuard;

  /// The project's files as they change (project-relative paths): the set's
  /// graph or source changing is read again.
  final Stream<String>? assetChanges;

  @override
  State<AnimatorOverrideSetEditor> createState() =>
      AnimatorOverrideSetEditorState();
}

/// The override set editor's state: its session, for a host or a test.
class AnimatorOverrideSetEditorState extends State<AnimatorOverrideSetEditor> {
  AnimatorOverrideSetSession? _session;
  AnimatorGraphSession? _preview;
  AnimatorSimulation? _simulation;
  String? _error;
  String? _toast;
  Timer? _toastTimer;
  final List<void Function()> _stops = [];
  StreamSubscription<String>? _changes;

  /// The open session; null while it opens, or when it could not.
  AnimatorOverrideSetSession? get session => _session;

  /// The graph played on the set's clips, as the preview runs it.
  AnimatorGraphSession? get preview => _preview;

  @override
  void initState() {
    super.initState();
    widget.setCloseGuard?.call(_mayLeave);
    _open();
  }

  Future<void> _open() async {
    try {
      final path = widget.path;
      final s = path == null
          ? (AnimatorOverrideSetSession(
              AnimatorOverrideSet(graphPath: widget.graphPath),
              root: widget.root,
            )..refresh())
          : await AnimatorOverrideSetSession.open(path, root: widget.root);
      if (!mounted) return s.dispose();
      final preview = AnimatorGraphSession(
        s.applied ?? const AnimatorGraph(),
        root: s.root,
      );
      _stops
        ..add(s.message.watch(() => _showToast(s.message.value)))
        // The preview follows the set: a clip swapped, a graph read.
        ..add(s.set.watch(() => _follow(s)))
        ..add(s.base.watch(() => _follow(s)));
      setState(() {
        _session = s;
        _preview = preview;
        _simulation = AnimatorSimulation(preview);
      });
      if (s.message.value != null) _showToast(s.message.value);
      _changes = widget.assetChanges?.listen((path) {
        if (path == s.set.value.graphPath || path == s.source) {
          s.refresh();
          _preview?.refreshClips();
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open the set: $e');
    }
  }

  void _follow(AnimatorOverrideSetSession s) {
    final p = _preview;
    final applied = s.applied;
    if (p == null || applied == null) return;
    final sourceChanged = p.graph.value.atlasPath != applied.atlasPath;
    p.graph.value = applied;
    if (sourceChanged) p.refreshClips();
    if (mounted) setState(() {});
  }

  void _showToast(String? text) {
    if (!mounted || text == null) return;
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  @override
  void dispose() {
    widget.setCloseGuard?.call(null);
    _toastTimer?.cancel();
    _changes?.cancel();
    for (final stop in _stops) {
      stop();
    }
    _simulation?.dispose();
    _preview?.dispose();
    _session?.dispose();
    super.dispose();
  }

  /// Saves the set: asks a new one for a name first.
  Future<void> save() async {
    final s = _session;
    if (s == null) return;
    var target = s.path;
    if (target == null) {
      const ext = '.${AnimatorOverrideSetSession.extension}';
      final stem = s.set.value.graphPath.split('/').last.split('.').first;
      final name = await showEditorPrompt(
        context,
        title: 'Name this override set',
        initial: '${stem.isEmpty ? 'character' : stem}_variant',
        actionLabel: 'Save',
        validate: (text) => RegExp(r'^[A-Za-z0-9_\-]*$').hasMatch(text)
            ? null
            : 'Letters, digits, _ and - only: it names a file.',
      );
      if (name == null || name.isEmpty || !mounted) return;
      target = '${widget.newSetFolder}/$name$ext';
      if (File('${s.root}/$target').existsSync() &&
          !await showEditorConfirm(
            context,
            title: 'Replace $name$ext?',
            message:
                'Another override set is saved there. Saving writes over '
                'it, and that cannot be undone.',
            confirmLabel: 'Replace',
          )) {
        return;
      }
    }
    try {
      widget.onSaved?.call(await s.save(to: target));
    } on FileSystemException catch (e) {
      _showToast('Could not save: ${e.message}');
    } catch (e) {
      _showToast('Could not save: $e');
    }
  }

  Future<bool> _mayLeave() {
    final s = _session;
    return mayLeaveUnsaved(
      context,
      dirty: s != null && s.isDirty,
      title: 'Save changes to this override set?',
      save: () async {
        await save();
        return !(_session?.isDirty ?? false);
      },
    );
  }

  /// Closes the editor, asking first when there is work not saved.
  Future<void> close() async {
    if (await _mayLeave()) widget.onClose?.call();
  }

  KeyEventResult _onKey(KeyEvent event) {
    final s = _session;
    if (s == null || event is! KeyDownEvent) return KeyEventResult.ignored;
    final ctrl = EditorKeys.primaryPressed;
    final key = event.logicalKey;
    if (ctrl && key == LogicalKeyboardKey.keyS) {
      save();
    } else if (ctrl && key == LogicalKeyboardKey.keyZ) {
      HardwareKeyboard.instance.isShiftPressed ? s.redo() : s.undo();
    } else if (ctrl && key == LogicalKeyboardKey.keyY) {
      s.redo();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Plays, for each of the graph's clips not yet swapped, the source's
  /// clip whose name holds it (`idle` → `Goblin_Idle`), as one step.
  void matchByName() {
    final s = _session;
    if (s == null) return;
    final clips = {...s.set.value.clips};
    var n = 0;
    for (final from in s.graphClips) {
      if (clips.containsKey(from)) continue;
      final lower = from.toLowerCase();
      final match = s.sourceClips.value
          .where((c) => c != from && c.toLowerCase().contains(lower))
          .firstOrNull;
      if (match == null) continue;
      clips[from] = match;
      n++;
    }
    if (n > 0) s.apply(s.set.value.copyWith(clips: clips));
    s.say(n == 0 ? 'No clips matched by name.' : 'Matched $n clips.');
  }

  @override
  Widget build(BuildContext context) {
    final s = _session;
    final preview = _preview, sim = _simulation;
    if (s == null || preview == null || sim == null) {
      return ColoredBox(
        color: EditorTheme.dialogBg,
        child: Center(
          child: _error == null
              ? const CircularProgressIndicator(strokeWidth: 2)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, style: animatorBodyStyle),
                    TextButton(
                      onPressed: widget.onClose,
                      child: const Text('Close'),
                    ),
                  ],
                ),
        ),
      );
    }
    return WorkspaceKeyScope(
      onKey: _onKey,
      child: Theme(
        data: animatorPanelTheme(Theme.of(context)),
        child: Material(
          color: EditorTheme.dialogBg,
          child: SignalConsumer(
            signals: [s.set, s.base, s.sourceClips],
            builder: (context, _) => Column(
              children: [
                _bar(s),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _table(s)),
                      VerticalDivider(
                        width: 1,
                        color: EditorTheme.borderStrong,
                      ),
                      SizedBox(
                        width: 520,
                        child: AnimatorPreviewPane(
                          session: preview,
                          simulation: sim,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_toast != null)
                  Container(
                    height: 24,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    color: EditorTheme.panelRaised,
                    child: Text(_toast!, style: animatorBodyStyle),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bar(AnimatorOverrideSetSession s) {
    final set = s.set.value;
    return WorkspaceHeader(
      icon: Icons.swap_horiz_rounded,
      title: 'Override set',
      file: s.fileName,
      dirty: s.isDirty,
      onSave: save,
      onUndo: s.canUndo ? s.undo : null,
      onRedo: s.canRedo ? s.redo : null,
      fullScreen: widget.fullScreen,
      onToggleFullScreen: widget.onToggleFullScreen,
      onClose: widget.onClose == null ? null : close,
      tools: [
        Text('Graph', style: animatorLabelStyle),
        const SizedBox(width: 6),
        SizedBox(
          width: 240,
          height: 24,
          child: AnimatorTextField(
            key: ValueKey('graph:${set.graphPath}'),
            value: set.graphPath,
            hint: 'the .animator.json it borrows',
            onSubmitted: s.setGraph,
          ),
        ),
        const SizedBox(width: 12),
        Text('Clips from', style: animatorLabelStyle),
        const SizedBox(width: 6),
        SizedBox(
          width: 240,
          height: 24,
          child: AnimatorTextField(
            key: ValueKey('source:${set.atlasPath}${set.modelPath}'),
            value: set.modelPath.isNotEmpty ? set.modelPath : set.atlasPath,
            hint: 'an atlas or a model; the graph\'s when empty',
            onSubmitted: s.setSource,
          ),
        ),
        EditorIconButton(
          icon: Icons.auto_fix_high_rounded,
          tooltip:
              'Match by name: swap each clip for the source clip whose '
              'name holds it',
          onTap: matchByName,
        ),
      ],
    );
  }

  Widget _table(AnimatorOverrideSetSession s) {
    if (s.base.value == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            s.set.value.graphPath.isEmpty
                ? 'Name the graph whose logic this set borrows.'
                : 'Reading ${s.set.value.graphPath}… (or it is not there)',
            style: animatorLabelStyle,
          ),
        ),
      );
    }
    final clips = s.graphClips;
    final offered = s.sourceClips.value;
    if (clips.isEmpty) {
      return Center(
        child: Text('The graph plays no clips.', style: animatorLabelStyle),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: Text('The graph plays', style: animatorLabelStyle),
              ),
              const SizedBox(width: 28),
              Expanded(
                child: Text('This set plays', style: animatorLabelStyle),
              ),
            ],
          ),
        ),
        for (final from in clips) _row(s, from, offered),
      ],
    );
  }

  Widget _row(AnimatorOverrideSetSession s, String from, List<String> offered) {
    final to = s.set.value.clips[from] ?? '';
    final played = to.isEmpty ? from : to;
    final missing = offered.isNotEmpty && !offered.contains(played);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(child: Text(from, style: animatorBodyStyle)),
          Icon(Icons.arrow_forward, size: 14, color: EditorTheme.textMuted),
          const SizedBox(width: 14),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 24,
                    child: AnimatorTextField(
                      key: ValueKey('clip:$from:$to'),
                      value: to,
                      hint: 'the same',
                      onSubmitted: (v) => s.setClip(from, v),
                    ),
                  ),
                ),
                if (offered.isNotEmpty)
                  Builder(
                    builder: (anchor) => EditorIconButton(
                      icon: Icons.arrow_drop_down,
                      tooltip: 'Pick a clip of the source',
                      onTap: () async {
                        final picked =
                            await showEditorMenuBelow<String>(anchor, [
                              editorMenuItem('', 'The same ($from)'),
                              for (final c in offered) editorMenuItem(c, c),
                            ]);
                        if (picked != null) s.setClip(from, picked);
                      },
                    ),
                  ),
                if (missing)
                  Tooltip(
                    message: 'The source has no clip "$played"',
                    child: Icon(
                      Icons.warning_amber_rounded,
                      size: 14,
                      color: EditorTheme.warning,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
