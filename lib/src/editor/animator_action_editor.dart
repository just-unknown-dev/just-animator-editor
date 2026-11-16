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
import 'animator_inspector.dart';

/// An `.animaction.json`: a clip game code plays on an animator's slot
/// layer, over what its states are doing — Unreal's montage. Its settings
/// and sections at the left; a strip of the clip with its sections,
/// windows, events and fades in the middle; the Simulate pane, playing it,
/// at the right.
class AnimatorActionEditor extends StatefulWidget {
  /// The editor, on the action at [path] — or a new one.
  const AnimatorActionEditor({
    super.key,
    this.path,
    this.root,
    this.newActionFolder = 'assets/animators',
    this.onClose,
    this.onSaved,
    this.fullScreen,
    this.onToggleFullScreen,
    this.setCloseGuard,
    this.assetChanges,
  });

  /// Project-relative `.animaction.json` to open; none starts a new one.
  final String? path;

  /// The project root; the working directory when null.
  final String? root;

  /// Where a new action is saved the first time.
  final String newActionFolder;

  /// Closes the editor; null hides Close.
  final VoidCallback? onClose;

  /// Called after each save with where the action was written.
  final void Function(String path)? onSaved;

  /// Whether the host is showing this filling the editor.
  final ValueListenable<bool>? fullScreen;

  /// Switches between a dialog over the editor and filling it.
  final VoidCallback? onToggleFullScreen;

  /// Where to leave the question asked before something else opens over
  /// this one: whether the unsaved work may go.
  final void Function(Future<bool> Function()? guard)? setCloseGuard;

  /// The project's files as they change: the action's source changing is
  /// read again.
  final Stream<String>? assetChanges;

  @override
  State<AnimatorActionEditor> createState() => AnimatorActionEditorState();
}

/// The action editor's state: its session, for a host or a test.
class AnimatorActionEditorState extends State<AnimatorActionEditor> {
  AnimatorActionSession? _session;
  AnimatorGraphSession? _preview;
  AnimatorSimulation? _simulation;
  String? _error;
  String? _toast;
  Timer? _toastTimer;
  final List<void Function()> _stops = [];
  StreamSubscription<String>? _changes;

  /// The open session; null while it opens, or when it could not.
  AnimatorActionSession? get session => _session;

  /// The graph the preview plays the action in.
  AnimatorGraphSession? get preview => _preview;

  @override
  void initState() {
    super.initState();
    widget.setCloseGuard?.call(_mayLeave);
    _open();
  }

  /// A graph of one state playing [a] round and round, for the preview.
  static AnimatorGraph _previewOf(AnimatorAction a) => AnimatorGraph(
    atlasPath: a.atlasPath,
    entry: a.title,
    states: [a.state.copyWith(loop: true)],
  );

  Future<void> _open() async {
    try {
      final path = widget.path;
      final s = path == null
          ? AnimatorActionSession(
              const AnimatorAction(clip: ''),
              root: widget.root,
            )
          : await AnimatorActionSession.open(path, root: widget.root);
      if (!mounted) return s.dispose();
      final preview = AnimatorGraphSession(
        _previewOf(s.action.value),
        root: s.root,
      )..refreshClips();
      _stops
        ..add(s.message.watch(() => _showToast(s.message.value)))
        ..add(s.action.watch(() => _follow(s)));
      _changes = widget.assetChanges?.listen((changed) {
        if (changed == s.action.value.atlasPath) {
          s.refreshClips();
          _preview?.refreshClips();
        }
      });
      setState(() {
        _session = s;
        _preview = preview;
        _simulation = AnimatorSimulation(preview);
      });
      if (s.message.value != null) _showToast(s.message.value);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open the action: $e');
    }
  }

  void _follow(AnimatorActionSession s) {
    final p = _preview;
    if (p == null) return;
    final next = _previewOf(s.action.value);
    final sourceChanged = p.graph.value.atlasPath != next.atlasPath;
    p.graph.value = next;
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

  /// Saves the action: asks a new one for a name first.
  Future<void> save() async {
    final s = _session;
    if (s == null) return;
    var target = s.path;
    if (target == null) {
      const ext = '.${AnimatorActionSession.extension}';
      final a = s.action.value;
      final name = await showEditorPrompt(
        context,
        title: 'Name this action',
        initial: a.title.isEmpty ? 'action' : a.title,
        actionLabel: 'Save',
        validate: (text) => RegExp(r'^[A-Za-z0-9_\-]*$').hasMatch(text)
            ? null
            : 'Letters, digits, _ and - only: it names a file.',
      );
      if (name == null || name.isEmpty || !mounted) return;
      target = '${widget.newActionFolder}/$name$ext';
      if (File('${s.root}/$target').existsSync() &&
          !await showEditorConfirm(
            context,
            title: 'Replace $name$ext?',
            message:
                'Another action is saved there. Saving writes over it, and '
                'that cannot be undone.',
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
      title: 'Save changes to this action?',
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

  @override
  Widget build(BuildContext context) {
    final s = _session;
    final sim = _simulation, preview = _preview;
    if (s == null || sim == null || preview == null) {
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
            signals: [s.action, s.sourceClips, s.clipLengths],
            builder: (context, _) => Column(
              children: [
                _bar(s),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(width: 340, child: _settings(s)),
                      VerticalDivider(
                        width: 1,
                        color: EditorTheme.borderStrong,
                      ),
                      Expanded(child: _middle(s, sim)),
                      VerticalDivider(
                        width: 1,
                        color: EditorTheme.borderStrong,
                      ),
                      SizedBox(
                        width: 460,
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

  Widget _bar(AnimatorActionSession s) {
    final a = s.action.value;
    final clips = s.sourceClips.value;
    return WorkspaceHeader(
      icon: Icons.movie_filter_outlined,
      title: 'Action',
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
          width: 200,
          height: 24,
          child: AnimatorTextField(
            key: ValueKey('source:${a.atlasPath}'),
            value: a.atlasPath,
            hint: 'an atlas (hero.json) or a model (hero.glb)',
            onSubmitted: (v) => s.apply(a.copyWith(atlasPath: v.trim())),
          ),
        ),
        const SizedBox(width: 12),
        Text('Clip', style: animatorLabelStyle),
        const SizedBox(width: 6),
        SizedBox(
          width: 140,
          height: 24,
          child: clips.isEmpty
              ? AnimatorTextField(
                  key: ValueKey('clip:${a.clip}'),
                  value: a.clip,
                  hint: 'the clip it plays',
                  onSubmitted: (v) => s.apply(a.copyWith(clip: v.trim())),
                )
              : AnimatorChoice<String>(
                  value: a.clip,
                  options: [...clips, if (!clips.contains(a.clip)) a.clip],
                  label: (c) => c.isEmpty ? 'pick a clip…' : c,
                  onChanged: (c) => s.apply(a.copyWith(clip: c)),
                ),
        ),
        EditorIconButton(
          icon: Icons.flip_rounded,
          isActive: a.mirror,
          tooltip: a.mirror
              ? 'Mirrored: play it as made'
              : 'Play it mirrored: left and right swapped',
          onTap: () => s.apply(a.copyWith(mirror: !a.mirror)),
        ),
      ],
    );
  }

  Widget _number(
    String label,
    double value,
    ValueChanged<double> onNumber, {
    String? tip,
  }) {
    final field = animatorLabelled(
      label,
      SizedBox(
        height: 26,
        child: AnimatorTextField.number(
          key: ValueKey('$label:$value'),
          value: '$value',
          atLeastZero: true,
          onNumber: onNumber,
        ),
      ),
    );
    return tip == null ? field : Tooltip(message: tip, child: field);
  }

  Widget _text(
    String label,
    String value,
    ValueChanged<String> onSubmitted, {
    String? hint,
  }) => animatorLabelled(
    label,
    SizedBox(
      height: 26,
      child: AnimatorTextField(
        key: ValueKey('$label:$value'),
        value: value,
        hint: hint,
        onSubmitted: onSubmitted,
      ),
    ),
  );

  Widget _settings(AnimatorActionSession s) {
    final a = s.action.value;
    void apply(AnimatorAction next) => s.apply(next);
    return ListView(
      padding: const EdgeInsets.all(10),
      children: [
        _text(
          'Name',
          a.name,
          (v) => apply(a.copyWith(name: v.trim())),
          hint: a.clip.isEmpty ? 'its clip\'s name' : a.clip,
        ),
        _text(
          'Slot',
          a.slot,
          (v) => apply(a.copyWith(slot: v.trim())),
          hint: "the graph's first slot",
        ),
        _number(
          'Speed',
          a.speed,
          (v) => apply(a.copyWith(speed: math.max(0.01, v))),
        ),
        _number(
          'Fade in',
          a.fadeIn,
          (v) => apply(a.copyWith(fadeIn: v)),
          tip: 'Seconds it fades in over, from what the layers below show',
        ),
        _number(
          'Fade out',
          a.fadeOut,
          (v) => apply(a.copyWith(fadeOut: v)),
          tip: 'Seconds before its end it starts fading out over',
        ),
        _text(
          'Tags',
          a.tags.join(', '),
          (v) => apply(
            a.copyWith(
              tags: [
                for (final t in v.split(','))
                  if (t.trim().isNotEmpty) t.trim(),
              ],
            ),
          ),
          hint: 'attack — game code asks for these',
        ),
        _sections(s),
        AnimatorInspector.eventsEditor(
          a.state,
          (st) => apply(a.copyWith(events: st.events)),
        ),
        AnimatorInspector.windowsEditor(
          a.state,
          (st) => apply(a.copyWith(windows: st.windows)),
        ),
      ],
    );
  }

  Widget _sections(AnimatorActionSession s) {
    final a = s.action.value;
    final names = [for (final x in a.sections) x.name];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'SECTIONS — for combos and holds',
                  style: animatorHeadingStyle,
                ),
              ),
              EditorIconButton(
                icon: Icons.add,
                tooltip:
                    'Add a section: game code jumps to it, or says it goes '
                    'next (animator.setNextSection)',
                onTap: s.addSection,
              ),
            ],
          ),
        ),
        if (a.sections.isEmpty)
          Text('None: the whole clip plays, once.', style: animatorLabelStyle),
        for (var i = 0; i < a.sections.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 26,
                        child: AnimatorTextField(
                          key: ValueKey('section-$i-${a.sections[i].name}'),
                          value: a.sections[i].name,
                          onSubmitted: (v) => v.trim().isEmpty
                              ? null
                              : s.updateSection(
                                  i,
                                  a.sections[i].copyWith(name: v.trim()),
                                ),
                        ),
                      ),
                    ),
                    for (final (label, value, set) in [
                      (
                        'from',
                        a.sections[i].from,
                        (double v) => a.sections[i].copyWith(from: v),
                      ),
                      (
                        'to',
                        a.sections[i].to,
                        (double v) => a.sections[i].copyWith(to: v),
                      ),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Tooltip(
                          message: '$label, 0–1 through the clip',
                          child: SizedBox(
                            width: 52,
                            height: 26,
                            child: AnimatorTextField.number(
                              key: ValueKey('section-$i-$label-$value'),
                              value: '$value',
                              atLeastZero: true,
                              onNumber: (v) =>
                                  s.updateSection(i, set(v.clamp(0.0, 1.0))),
                            ),
                          ),
                        ),
                      ),
                    EditorIconButton(
                      icon: Icons.close,
                      tooltip: 'Remove',
                      onTap: () => s.updateSection(i, null),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Text('then', style: animatorLabelStyle),
                    const SizedBox(width: 6),
                    Expanded(
                      child: AnimatorChoice<String>(
                        value: a.sections[i].next,
                        options: [
                          '',
                          for (final n in names)
                            if (n != a.sections[i].name) n,
                        ],
                        label: (n) => n.isEmpty ? 'the end' : n,
                        onChanged: (n) =>
                            s.updateSection(i, a.sections[i].copyWith(next: n)),
                      ),
                    ),
                    InkWell(
                      onTap: () => s.updateSection(
                        i,
                        a.sections[i].copyWith(loop: !a.sections[i].loop),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            a.sections[i].loop
                                ? Icons.check_box
                                : Icons.check_box_outline_blank,
                            size: 14,
                            color: EditorTheme.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text('loops', style: animatorBodyStyle),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _middle(AnimatorActionSession s, AnimatorSimulation sim) {
    final a = s.action.value;
    final problems = a.validate();
    final seconds = s.seconds;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(
          seconds == null
              ? 'The clip, 0 to 1 (its length is not known: name where the '
                    'clips come from)'
              : 'The clip: ${seconds.toStringAsFixed(2)} s at its speed',
          style: animatorLabelStyle,
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 110,
          child: ListenableBuilder(
            listenable: sim,
            builder: (context, _) {
              final base = sim.output?.base;
              final p = base?.progress;
              return CustomPaint(
                painter: _ActionStripPainter(
                  a,
                  seconds: seconds,
                  playhead: p == null ? null : p - p.floorToDouble(),
                ),
                size: Size.infinite,
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        if (problems.isEmpty)
          Text(
            "Play it from game code: animator.playAction('"
            "${s.path ?? 'assets/animators/${a.title}.animaction.json'}')",
            style: animatorLabelStyle,
          )
        else
          for (final p in problems)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 14,
                    color: EditorTheme.warning,
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Text(p, style: animatorBodyStyle)),
                ],
              ),
            ),
      ],
    );
  }
}

/// The clip, end to end: its sections as spans, its windows as bands
/// under them, its events as ticks, its fades as ramps, and where the
/// preview plays now.
final class _ActionStripPainter extends CustomPainter {
  _ActionStripPainter(this.action, {this.seconds, this.playhead});

  final AnimatorAction action;
  final double? seconds;
  final double? playhead;

  static const _sectionColours = [Color(0xFF3D6FA8), Color(0xFF5A4FA0)];

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final bar = Rect.fromLTWH(0, 18, w, 34);
    canvas.drawRRect(
      RRect.fromRectAndRadius(bar, const Radius.circular(4)),
      Paint()..color = EditorTheme.panelRaised,
    );
    void label(String text, Offset at, {Color? colour, double size = 10}) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: size,
            color: colour ?? EditorTheme.textSecondary,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(0, w - at.dx));
      tp.paint(canvas, at);
    }

    for (var i = 0; i < action.sections.length; i++) {
      final s = action.sections[i];
      final r = Rect.fromLTRB(s.from * w, bar.top, s.to * w, bar.bottom);
      canvas.drawRect(
        r.deflate(1),
        Paint()
          ..color = _sectionColours[i % 2].withValues(
            alpha: s.loop ? 0.9 : 0.7,
          ),
      );
      label(
        '${s.name}${s.loop ? ' ⟳' : ''}${s.next.isEmpty ? '' : ' → ${s.next}'}',
        Offset(r.left + 4, bar.top + 4),
        colour: Colors.white,
      );
    }
    // The fades, as ramps over the bar's ends.
    final total = seconds;
    if (total != null && total > 0) {
      final ramp = Paint()..color = const Color(0x66FFFFFF);
      final inW = (action.fadeIn / total).clamp(0.0, 1.0) * w;
      final outW = (action.fadeOut / total).clamp(0.0, 1.0) * w;
      canvas
        ..drawPath(
          Path()
            ..moveTo(0, bar.bottom)
            ..lineTo(inW, bar.top)
            ..lineTo(inW, bar.bottom)
            ..close(),
          ramp,
        )
        ..drawPath(
          Path()
            ..moveTo(w - outW, bar.top)
            ..lineTo(w, bar.bottom)
            ..lineTo(w - outW, bar.bottom)
            ..close(),
          ramp,
        );
    }
    // Windows under the bar.
    var row = 0;
    for (final win in action.windows) {
      final top = bar.bottom + 4 + row * 12.0;
      final r = Rect.fromLTRB(win.from * w, top, win.to * w, top + 10);
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(3)),
        Paint()..color = const Color(0xAAE6A23C),
      );
      label(win.name, Offset(r.left + 3, top - 1), colour: Colors.black);
      row = (row + 1) % 3;
    }
    // Events over the bar.
    for (final e in action.events) {
      final x = e.at * w;
      canvas.drawLine(
        Offset(x, 10),
        Offset(x, bar.bottom),
        Paint()
          ..color = EditorTheme.warning
          ..strokeWidth = 2,
      );
      label(e.name, Offset(x + 3, 0), colour: EditorTheme.warning);
    }
    final head = playhead;
    if (head != null) {
      final x = head.clamp(0.0, 1.0) * w;
      canvas.drawLine(
        Offset(x, bar.top - 4),
        Offset(x, bar.bottom + 4),
        Paint()
          ..color = const Color(0xFF7DE6B1)
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_ActionStripPainter old) =>
      !identical(old.action, action) ||
      old.seconds != seconds ||
      old.playhead != playhead;
}
