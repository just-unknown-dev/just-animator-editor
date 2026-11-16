import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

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
import 'animator_machine_view.dart';
import 'animator_inspector.dart';
import 'animator_live.dart';
import 'animator_live_pane.dart';
import 'animator_recording.dart';
import 'animator_side_panel.dart';

/// The animation state machine, as a graph: Unity's Animator window. The
/// layers, parameters and clips at the left; the machine shown in the
/// middle — states, sub-machines, conduits and aliases as nodes,
/// transitions as arrows; the inspector at the right, editing whatever is
/// selected. Simulate opens a pane under the graph that runs it without
/// the game, and lights what it decides; while a game runs the graph, the
/// Live pane takes its place, and the graph lights what the game does.
class AnimatorGraphEditor extends StatefulWidget {
  /// The editor, on the graph at [path] — or a new one.
  const AnimatorGraphEditor({
    super.key,
    this.path,
    this.root,
    this.newGraphFolder = 'assets/animators',
    this.onClose,
    this.onSaved,
    this.live,
    this.fullScreen,
    this.onToggleFullScreen,
    this.setCloseGuard,
    this.bindings,
    this.behaviours,
    this.assetChanges,
    this.onEditMask,
  });

  /// Project-relative `.animator.json` to open; none starts a new graph.
  final String? path;

  /// The project root; the working directory when null.
  final String? root;

  /// Where a new graph is saved the first time.
  final String newGraphFolder;

  /// Closes the editor; null hides Close.
  final VoidCallback? onClose;

  /// Called after each save with where the graph was written.
  final void Function(String path)? onSaved;

  /// Where a running game is looked at: the animators that run this graph,
  /// polled to light what they do and to set their parameters. None
  /// without a game.
  final AnimatorLiveFeed? live;

  /// Whether the host is showing this filling the editor; null where there
  /// is no such choice.
  final ValueListenable<bool>? fullScreen;

  /// Switches between a dialog over the editor and filling it.
  final VoidCallback? onToggleFullScreen;

  /// Where to leave the question a host asks before it opens something
  /// else over this one: whether the unsaved work may go. Null clears it.
  final void Function(Future<bool> Function()? guard)? setCloseGuard;

  /// What a parameter can be bound to: the edited engine's
  /// (`context.animatorBindings`). The engine's own when null.
  final AnimatorBindings? bindings;

  /// The game code a state can run: the edited engine's
  /// (`context.animatorBehaviours`). None offered when null.
  final AnimatorBehaviours? behaviours;

  /// The project's files as they change (project-relative paths): one the
  /// graph takes its clips from is read again at once. Without it, the
  /// source is looked at every second.
  final Stream<String>? assetChanges;

  /// Opens the bone mask at a path (null: a new one) where it is edited —
  /// Rig Studio, when the editor has it; whether anything could.
  final bool Function(String? path)? onEditMask;

  @override
  State<AnimatorGraphEditor> createState() => AnimatorGraphEditorState();
}

/// The editor's state: the open session, for a host or a test.
class AnimatorGraphEditorState extends State<AnimatorGraphEditor> {
  AnimatorGraphSession? _session;
  String? _error;
  final GlobalKey<AnimatorMachineViewState> _canvas = GlobalKey();
  Timer? _livePoll;
  Timer? _clipPoll;
  StreamSubscription<String>? _changes;
  List<AnimatorLiveInstance> _instances = const [];
  Object? _pickedInstance;
  bool _livePaneOpen = true;
  AnimatorLiveInstance? _lastInstance;
  double? _scrubAt;
  bool _templatePicked = false;
  String? _toast;
  Timer? _toastTimer;
  VoidCallback? _stopMessages;
  AnimatorSimulation? _simulation;
  bool _simulating = false;
  double _paneHeight = 260;

  /// The open session; null while it opens, or when it could not.
  AnimatorGraphSession? get session => _session;

  /// The animator of the running game being shown: the one picked, else
  /// the feed's first (the selected entity's). Null while none runs this
  /// graph.
  AnimatorLiveInstance? get liveInstance {
    for (final i in _instances) {
      if (i.id == _pickedInstance) return i;
    }
    return _instances.firstOrNull;
  }

  /// Shows [instance]'s animator, of those running this graph.
  void pickInstance(Object instance) =>
      setState(() => _pickedInstance = instance);

  /// The graph run without the game, while the Simulate pane is open; null
  /// when it is shut.
  AnimatorSimulation? get simulation => _simulating ? _simulation : null;

  /// Opens or shuts the Simulate pane. Shutting it pauses the simulation;
  /// opening it again carries on where it was.
  void toggleSimulate() {
    final s = _session;
    if (s == null) return;
    setState(() {
      _simulating = !_simulating;
      final sim = _simulation ??= AnimatorSimulation(s);
      if (!_simulating) sim.setPlaying(false);
    });
  }

  @override
  void initState() {
    super.initState();
    widget.setCloseGuard?.call(_mayLeave);
    _open();
    if (widget.live != null) {
      // Often enough for the progress bars to move smoothly; a frame is
      // drawn only while something runs the graph, or just stopped.
      _livePoll = Timer.periodic(
        const Duration(milliseconds: 50),
        (_) => _pollLive(),
      );
    }
  }

  void _pollLive() {
    final path = _session?.path;
    final now = path == null
        ? const <AnimatorLiveInstance>[]
        : widget.live!.instancesOf(path);
    if (!mounted || (now.isEmpty && _instances.isEmpty)) return;
    setState(() {
      // A new run: what was scrubbed to is of the last.
      if (_instances.isEmpty) _scrubAt = null;
      _instances = now;
      if (liveInstance case final live?) _lastInstance = live;
    });
  }

  /// The time the rewind debugger is scrubbed to; null while it follows
  /// the game.
  double? get scrubAt => _scrubAt;

  /// Scrubs the rewind debugger to [time]; null follows the game again.
  void scrubTo(double? time) => setState(() => _scrubAt = time);

  /// What the layer shown was doing in [frame].
  AnimatorLiveLight? _lightOfFrame(
    AnimatorFrame frame,
    AnimatorGraphSession s,
  ) {
    final layer = s.focus.value.layer;
    if (layer >= frame.layers.length) return null;
    final l = frame.layers[layer];
    if (l.path.isEmpty) return null;
    final p = l.progress;
    return AnimatorLiveLight(
      l.path,
      crossfade: l.transitionProgress,
      progress: p - p.floorToDouble(),
      weights: l.leaves.length > 1
          ? [for (final leaf in l.leaves) leaf.weight]
          : const [],
    );
  }

  /// What [out] says the layer shown is doing.
  AnimatorLiveLight? _lightOf(AnimatorOutput? out, AnimatorGraphSession s) {
    final layer = s.focus.value.layer;
    if (out == null || layer >= out.layers.length) return null;
    return AnimatorLiveLight.of(out.layers[layer]);
  }

  Future<void> _open() async {
    try {
      final path = widget.path;
      final s = path == null
          ? AnimatorGraphSession(
              const AnimatorGraph(),
              root: widget.root,
              bindings: widget.bindings,
              behaviours: widget.behaviours,
            )
          : await AnimatorGraphSession.open(
              path,
              root: widget.root,
              bindings: widget.bindings,
              behaviours: widget.behaviours,
            );
      if (!mounted) return s.dispose();
      _stopMessages = s.message.watch(() => _showToast(s.message.value));
      setState(() => _session = s);
      if (s.message.value != null) _showToast(s.message.value);
      // The clip source is read away from the UI thread, and looked at
      // again now and then: another tool may write a new atlas.
      s
        ..editMask = widget.onEditMask
        ..refreshClips()
        ..refreshMaskFiles();
      final changes = widget.assetChanges;
      if (changes != null) {
        _changes = changes.listen((path) {
          final source = _session?.graph.value.atlasPath.trim();
          if (source != null && source == path) _session?.refreshClips();
          if (BoneMaskFile.isMask(path)) _session?.refreshMaskFiles();
        });
      } else {
        _clipPoll = Timer.periodic(
          const Duration(seconds: 1),
          (_) => _session?.refreshClips(),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open the graph: $e');
    }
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
    _livePoll?.cancel();
    _clipPoll?.cancel();
    _changes?.cancel();
    _toastTimer?.cancel();
    _stopMessages?.call();
    _simulation?.dispose();
    _session?.dispose();
    super.dispose();
  }

  /// Saves the graph: asks a new one for a name first, offering one no
  /// graph has yet, and asks before writing over another graph.
  Future<void> save() async {
    final s = _session;
    if (s == null) return;
    var target = s.path;
    if (target == null) {
      const ext = '.${AnimatorGraphSession.extension}';
      final folder = '${s.root}/${widget.newGraphFolder}';
      final name = await showEditorPrompt(
        context,
        title: 'Name this animator',
        // A name no graph has yet: taking the one offered never writes
        // over another.
        initial: _freeName(folder, 'character', ext),
        actionLabel: 'Save',
        validate: (text) => RegExp(r'^[A-Za-z0-9_\-]*$').hasMatch(text)
            ? null
            : 'Letters, digits, _ and - only: it names a file.',
      );
      if (name == null || name.isEmpty || !mounted) return;
      target = '${widget.newGraphFolder}/$name$ext';
      if (File('$folder/$name$ext').existsSync() &&
          !await _mayReplace('$name$ext')) {
        return;
      }
    }
    try {
      widget.onSaved?.call(await s.save(to: target));
    } on FormatException catch (e) {
      _showToast('Could not save: ${e.message}');
    } on FileSystemException catch (e) {
      _showToast(
        'Could not save: ${e.osError == null ? e.message : '${e.message} '
                  '(${e.osError!.message})'}',
      );
    } catch (e) {
      _showToast('Could not save: $e');
    }
  }

  /// [stem], or `stem_2`, `stem_3`… — the first with no `<stem><ext>` in
  /// [folder].
  static String _freeName(String folder, String stem, String ext) {
    if (!File('$folder/$stem$ext').existsSync()) return stem;
    for (var i = 2; ; i++) {
      if (!File('$folder/${stem}_$i$ext').existsSync()) return '${stem}_$i';
    }
  }

  /// Whether saving may write over [file], another graph's.
  Future<bool> _mayReplace(String file) async {
    if (!mounted) return false;
    return showEditorConfirm(
      context,
      title: 'Replace $file?',
      message:
          'Another animator graph is saved there. Saving writes over it, '
          'and that cannot be undone.',
      confirmLabel: 'Replace',
    );
  }

  /// Whether it is fine to go: nothing unsaved, or the author said what
  /// to do with it — and if that was Save, it saved.
  Future<bool> _mayLeave() {
    final s = _session;
    return mayLeaveUnsaved(
      context,
      dirty: s != null && s.isDirty,
      title: 'Save changes to this animator?',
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

  /// The editor's keys. [WorkspaceKeyScope] hands over only those pressed
  /// while nothing is being typed.
  KeyEventResult _onKey(KeyEvent event) {
    final s = _session;
    if (s == null || event is! KeyDownEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final ctrl = EditorKeys.primaryPressed;
    final key = event.logicalKey;
    if (ctrl && key == LogicalKeyboardKey.keyS) {
      save();
    } else if (ctrl && key == LogicalKeyboardKey.keyZ) {
      keys.isShiftPressed ? s.redo() : s.undo();
    } else if (ctrl && key == LogicalKeyboardKey.keyY) {
      s.redo();
    } else if (key == LogicalKeyboardKey.escape) {
      if (!(_canvas.currentState?.cancelLink() ?? false)) s.select(null);
    } else if (EditorKeys.isDeleteKey(key)) {
      // Delete, and the Mac's delete key (Backspace), as across the editor.
      s.deleteSelection();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final s = _session;
    if (s == null) {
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
            signals: [
              s.graph,
              s.selection,
              s.selected,
              s.focus,
              s.clips,
              s.clipLengths,
              s.maskFiles,
              s.externalClips,
            ],
            builder: (context, _) => Column(
              children: [
                _bar(s),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 272,
                        child: AnimatorSidePanel(session: s),
                      ),
                      VerticalDivider(
                        width: 1,
                        color: EditorTheme.borderStrong,
                      ),
                      Expanded(child: _middle(s)),
                      VerticalDivider(
                        width: 1,
                        color: EditorTheme.borderStrong,
                      ),
                      SizedBox(
                        width: 320,
                        child: AnimatorInspector(
                          key: ValueKey(s.selection.value),
                          session: s,
                          clips: [...s.clips.value, ...s.externalClips.value],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The machine, and under it the Simulate pane when it is open: then
  /// the graph lights what the simulation decides for the layer shown,
  /// rather than what a running game does. Else, while a game runs this
  /// graph, the Live pane, and the graph lights the game's animator.
  Widget _middle(AnimatorGraphSession s) {
    final sim = simulation;
    final instance = liveInstance;
    if (sim == null) {
      final feed = widget.live;
      final shownId = instance?.id ?? _lastInstance?.id;
      final recording = shownId == null ? null : feed?.recordingOf(shownId);
      final at = _scrubAt;
      final frame = at == null ? null : recording?.frameAt(at);
      final canvas = AnimatorMachineView(
        key: _canvas,
        session: s,
        light: frame != null
            ? _lightOfFrame(frame, s)
            : _lightOf(instance?.animator.output, s),
        toast: _toast,
        clips: s.clips.value,
      );
      final recorded = recording != null && !recording.isEmpty;
      if (instance == null && recorded) {
        // The game stopped: what was recorded is still to be scrubbed.
        return _withPane(
          canvas,
          _livePaneOpen
              ? AnimatorLivePane(
                  graph: s.graph.value,
                  label: _lastInstance?.label ?? '',
                  recording: recording,
                  scrubAt: _scrubAt,
                  onScrub: scrubTo,
                )
              : null,
        );
      }
      if (instance == null) {
        return _offersTemplates(s)
            ? Stack(
                children: [
                  Positioned.fill(child: canvas),
                  // At the foot, out of the way of the canvas's menu and
                  // of clips dropped on it.
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 44,
                    child: Center(child: _templates(s)),
                  ),
                ],
              )
            : canvas;
      }
      final live = feed!;
      return _withPane(
        canvas,
        _livePaneOpen
            ? AnimatorLivePane(
                graph: s.graph.value,
                instance: instance,
                events: live.eventsOf(instance.id),
                now: live.now,
                recording: recording,
                recordingOn: live.isRecording(instance.id),
                onRecord: (on) => setState(() => live.record(instance, on: on)),
                scrubAt: _scrubAt,
                onScrub: scrubTo,
              )
            : null,
      );
    }
    return _withPane(
      ListenableBuilder(
        listenable: sim,
        builder: (context, _) => AnimatorMachineView(
          key: _canvas,
          session: s,
          light: _lightOf(sim.output, s),
          toast: _toast,
          clips: s.clips.value,
        ),
      ),
      AnimatorPreviewPane(session: s, simulation: sim),
    );
  }

  /// Whether the canvas offers the templates: a new graph, still empty.
  bool _offersTemplates(AnimatorGraphSession s) {
    final g = s.graph.value;
    return !_templatePicked &&
        s.path == null &&
        g.states.isEmpty &&
        g.machines.isEmpty &&
        g.layers.isEmpty;
  }

  /// Starts the new graph from [template], its clips from the source
  /// already named.
  void useTemplate(AnimatorTemplate template) {
    final s = _session;
    if (s == null) return;
    setState(() => _templatePicked = true);
    if (template == AnimatorTemplate.empty) return;
    s.apply(template.build(atlasPath: s.graph.value.atlasPath));
    s.say(
      'Started from "${template.label}": name where its clips come from above.',
    );
  }

  Widget _templates(AnimatorGraphSession s) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: EditorTheme.panelRaised,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: EditorTheme.borderStrong),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Start from', style: animatorLabelStyle),
        const SizedBox(width: 8),
        for (final t in AnimatorTemplate.values)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Tooltip(
              message: t.description,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => useTemplate(t),
                child: Text(t.label, style: animatorBodyStyle),
              ),
            ),
          ),
        EditorIconButton(
          icon: Icons.close_rounded,
          tooltip: 'Start from nothing',
          onTap: () => useTemplate(AnimatorTemplate.empty),
        ),
      ],
    ),
  );

  /// [canvas] with [pane] under it, the line between them dragged to share
  /// the height; [canvas] alone when there is no pane.
  Widget _withPane(Widget canvas, Widget? pane) {
    if (pane == null) return canvas;
    return LayoutBuilder(
      builder: (context, box) {
        final double height = _paneHeight.clamp(
          140.0,
          math.max(140.0, box.maxHeight - 160).toDouble(),
        );
        return Column(
          children: [
            Expanded(child: canvas),
            MouseRegion(
              cursor: SystemMouseCursors.resizeRow,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: (d) =>
                    setState(() => _paneHeight = height - d.delta.dy),
                child: Container(height: 5, color: EditorTheme.borderStrong),
              ),
            ),
            SizedBox(height: height, child: pane),
          ],
        );
      },
    );
  }

  /// The header's live tools: which animator is shown — a menu of them
  /// when several run the graph — and the Live pane's switch.
  List<Widget> _liveTools(AnimatorLiveInstance live) {
    final path = live.animator.stateOf(_session?.focus.value.layer ?? 0);
    final style = animatorLabelStyle.copyWith(color: const Color(0xFF7DE6B1));
    final label = Text(
      '● LIVE  ${live.label}${path.isEmpty ? '' : ' · $path'}',
      style: style,
    );
    return [
      if (_instances.length < 2)
        label
      else
        Builder(
          builder: (anchor) => InkWell(
            onTap: () async {
              final picked = await showEditorMenuBelow<Object>(anchor, [
                for (final i in _instances)
                  editorMenuItem(
                    i.id,
                    i.label,
                    icon: i.id == live.id ? Icons.check : null,
                  ),
              ]);
              if (picked != null) pickInstance(picked);
            },
            child: Row(
              children: [
                label,
                Icon(Icons.arrow_drop_down, size: 16, color: style.color),
              ],
            ),
          ),
        ),
      if (simulation == null)
        EditorIconButton(
          icon: _livePaneOpen
              ? Icons.keyboard_arrow_down_rounded
              : Icons.keyboard_arrow_up_rounded,
          tooltip: _livePaneOpen ? 'Shut the Live pane' : 'Open the Live pane',
          onTap: () => setState(() => _livePaneOpen = !_livePaneOpen),
        ),
      const SizedBox(width: 6),
    ];
  }

  Widget _bar(AnimatorGraphSession s) {
    final g = s.graph.value;
    final problems = [
      ...AnimatorChecks.of(
        g,
        bindings: s.bindings,
        behaviours: s.behaviours,
        maskFiles: s.maskFiles.value,
      ),
      for (final p in s.clipProblems()) AnimatorProblem(p),
    ];
    final hasDuplicates =
        {for (final st in g.states) st.name}.length < g.states.length ||
        {for (final p in g.parameters) p.name}.length < g.parameters.length;
    return WorkspaceHeader(
      icon: Icons.account_tree_outlined,
      title: 'Animator',
      file: s.fileName,
      dirty: s.isDirty,
      onSave: save,
      onUndo: s.canUndo ? s.undo : null,
      onRedo: s.canRedo ? s.redo : null,
      fullScreen: widget.fullScreen,
      onToggleFullScreen: widget.onToggleFullScreen,
      onClose: widget.onClose == null ? null : close,
      tools: [
        Text('Clips from', style: animatorLabelStyle),
        const SizedBox(width: 6),
        SizedBox(
          width: 260,
          height: 24,
          child: AnimatorTextField(
            key: ValueKey('atlas:${g.atlasPath}'),
            value: g.atlasPath,
            hint: 'an atlas (hero.json) or a 3D model (hero.glb)',
            onSubmitted: (v) => s.apply(g.copyWith(atlasPath: v.trim())),
          ),
        ),
        EditorIconButton(
          icon: Icons.auto_awesome_motion_outlined,
          tooltip: 'Add a state for every clip in the atlas or model',
          onTap: () async {
            final n = s.addStatesForClips(await s.readClipNames());
            s.say(
              n == 0
                  ? 'No new clips found. Is the atlas path right?'
                  : 'Added $n states.',
            );
          },
        ),
      ],
      trailing: [
        AnimatorPillButton(
          icon: Icons.slow_motion_video_rounded,
          label: 'Simulate',
          tooltip: _simulating
              ? 'Shut the Simulate pane'
              : 'Simulate: run the graph here, without the game',
          active: _simulating,
          onTap: toggleSimulate,
        ),
        const SizedBox(width: 6),
        if (liveInstance case final live?)
          ..._liveTools(live)
        else if (_lastInstance case final last?
            when widget.live?.recordingOf(last.id)?.isEmpty == false)
          EditorIconButton(
            icon: _livePaneOpen
                ? Icons.keyboard_arrow_down_rounded
                : Icons.keyboard_arrow_up_rounded,
            tooltip: _livePaneOpen
                ? 'Shut the recording'
                : 'Open the recording of ${last.label}',
            onTap: () => setState(() => _livePaneOpen = !_livePaneOpen),
          ),
        if (hasDuplicates)
          EditorIconButton(
            icon: Icons.drive_file_rename_outline,
            tooltip:
                'Rename duplicates: give each state and parameter that '
                'shares a name with an earlier one a name of its own',
            color: EditorTheme.warning,
            onTap: () {
              final n = s.renameDuplicates();
              s.say('Renamed $n.');
            },
          ),
        if (problems.isNotEmpty)
          Builder(
            builder: (anchor) => Tooltip(
              message: [for (final p in problems) p.message].join('\n'),
              child: InkWell(
                // A list of them: picking one goes to where it is.
                onTap: () async {
                  final picked =
                      await showEditorMenuBelow<AnimatorProblem>(anchor, [
                        for (final p in problems)
                          editorMenuItem(
                            p,
                            p.message,
                            icon: p.serious
                                ? Icons.error_outline
                                : Icons.info_outline,
                            color: p.serious ? EditorTheme.warning : null,
                          ),
                      ]);
                  final at = picked?.at;
                  if (picked == null || at == null) return;
                  s.goTo(at);
                  if (picked.node != null) {
                    s.select(AnimatorGraphSelection.state(picked.node!));
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 14,
                        color: EditorTheme.warning,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        '${problems.length}',
                        style: animatorLabelStyle.copyWith(
                          color: EditorTheme.warning,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
