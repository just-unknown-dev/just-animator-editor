import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:meta/meta.dart' show internal;

import '../session/session.dart';
import 'animator_blend_space.dart';
import 'animator_fields.dart';
import 'animator_transition_timeline.dart';

/// The side panel that edits what is selected in the machine shown: a
/// state, a sub-machine, a conduit, an alias, a transition, an entry
/// transition or a comment.
@internal
class AnimatorInspector extends StatelessWidget {
  const AnimatorInspector({
    super.key,
    required this.session,
    required this.clips,
  });

  /// The graph being edited.
  final AnimatorGraphSession session;

  /// The clips a state can play: the clip source's.
  final List<String> clips;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final m = s.machine;
    final sel = s.selection.value;
    final kind = sel?.state == null ? null : m.kindOf(sel!.state!);
    final index = sel?.transitionInMachine(m);
    final entry = sel?.entry != null && sel!.entry! < m.entryTransitions.length
        ? sel.entry
        : null;
    final comment = sel?.comment != null && sel!.comment! < m.comments.length
        ? sel.comment
        : null;
    String arrow(String from, String to) => '$from  →  $to';
    final _Header? header;
    final Widget body;
    switch (kind) {
      case AnimatorNodeKind.state:
        final st = m.stateNamed(sel!.state!)!;
        header = _Header(
          'STATE',
          st.name,
          st.empty
              ? Icons.crop_square_rounded
              : st.blend != null
              ? Icons.blur_linear
              : Icons.play_arrow_rounded,
          m.entryName == st.name
              ? AnimatorColors.entryState
              : st.empty
              ? EditorTheme.textSecondary
              : st.blend != null
              ? AnimatorColors.blend
              : AnimatorColors.state,
          note: m.entryName == st.name ? 'entry' : null,
        );
        body = _state(s, st);
      case AnimatorNodeKind.machine:
        final sub = m.machineNamed(sel!.state!)!;
        header = _Header(
          'SUB-MACHINE',
          sub.name,
          Icons.layers_outlined,
          AnimatorColors.machine,
        );
        body = _machine(s, sub);
      case AnimatorNodeKind.conduit:
        header = _Header(
          'CONDUIT',
          sel!.state!,
          Icons.call_split_rounded,
          AnimatorColors.conduit,
        );
        body = _conduit(s, sel.state!);
      case AnimatorNodeKind.alias:
        header = _Header(
          'ALIAS',
          sel!.state!,
          Icons.alt_route_rounded,
          AnimatorColors.any,
        );
        body = _alias(s, m.aliasNamed(sel.state!)!);
      case null when index != null:
        final t = m.transitions[index];
        header = _Header(
          'TRANSITION',
          arrow(t.isFromAny ? 'Any State' : t.from, t.toExit ? 'Exit' : t.to),
          Icons.arrow_right_alt_rounded,
          t.solo ? AnimatorColors.solo : EditorTheme.accent,
          note: t.mute ? 'muted' : null,
        );
        body = _transition(s, index, t);
      case null when entry != null:
        header = _Header(
          'ENTRY TRANSITION',
          arrow('Entry', m.entryTransitions[entry].to),
          Icons.login_rounded,
          AnimatorColors.entry,
        );
        body = _entry(s, entry);
      case null when comment != null:
        final text = m.comments[comment].text.trim();
        header = _Header(
          'COMMENT',
          text.isEmpty ? 'Comment' : text.split('\n').first,
          Icons.sticky_note_2_outlined,
          m.comments[comment].color == null
              ? EditorTheme.textSecondary
              : Color(m.comments[comment].color!),
        );
        body = _comment(s, comment);
      case _:
        header = null;
        body = const EditorEmptyState(
          icon: Icons.ads_click_rounded,
          title: 'Nothing selected',
          hint:
              'Select a node or a wire to edit it.\n\nA state plays one '
              'clip — or a blend of them. A wire is a way out of it, taken '
              'when all its conditions hold. Any State leads somewhere from '
              'wherever the machine is — a hit, a death. A sub-machine '
              'groups states; double-click it to go in. A conduit is a '
              'branch passed straight through; an alias stands for some '
              'states as the source of wires.',
        );
    }
    return ColoredBox(
      color: EditorTheme.menuBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?header,
          Expanded(
            child: header == null
                ? body
                : SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
                    child: body,
                  ),
          ),
        ],
      ),
    );
  }

  // ── Small parts ──────────────────────────────────────────────────────────

  static Widget _text(
    String value,
    ValueChanged<String> onSubmitted, {
    String? hint,
    Key? key,
  }) => SizedBox(
    height: 26,
    child: AnimatorTextField(
      key: key,
      value: value,
      hint: hint,
      onSubmitted: onSubmitted,
    ),
  );

  static Widget _number(
    double value,
    ValueChanged<double> onNumber, {
    bool atLeastZero = false,
    double? width,
    Key? key,
  }) => SizedBox(
    height: 26,
    width: width,
    child: AnimatorTextField.number(
      key: key,
      value: '$value',
      atLeastZero: atLeastZero,
      onNumber: onNumber,
    ),
  );

  static Widget _check(
    String label,
    bool value,
    ValueChanged<bool> onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 2),
    child: AnimatorToggleRow(label: label, value: value, onChanged: onChanged),
  );

  static Widget _heading(String text, {VoidCallback? onAdd, String? addTip}) =>
      AnimatorHeading(text, onAdd: onAdd, addTip: addTip);

  static Widget _remove(VoidCallback onTap) =>
      EditorIconButton(icon: Icons.close, tooltip: 'Remove', onTap: onTap);

  static Widget _delete(VoidCallback onTap) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: Align(
      alignment: Alignment.centerRight,
      child: EditorButton(
        label: 'Delete',
        icon: Icons.delete_outline_rounded,
        kind: EditorButtonKind.danger,
        onPressed: onTap,
      ),
    ),
  );

  /// Seconds one pass of [state] takes, from the clip source's lengths;
  /// null when not known.
  static double? _lengthOf(AnimatorGraphSession s, AnimatorState? state) {
    if (state == null || state.empty) return null;
    final lengths = s.clipLengths.value;
    final tree = state.blend;
    final clip = tree == null
        ? state.clipName
        : tree.clips.isEmpty
        ? null
        : tree.clips.first;
    final length = clip == null ? null : lengths[clip];
    if (length == null || length <= 0) return null;
    final speed = state.speed.abs();
    return speed > 0 ? length / speed : length;
  }

  List<String> _numbers(AnimatorGraphSession s) => [
    for (final p in s.graph.value.parameters)
      if (p.type == AnimatorParameterType.float ||
          p.type == AnimatorParameterType.int)
        p.name,
  ];

  static bool _isModel(String source) {
    final lower = source.trim().toLowerCase();
    return lower.endsWith('.glb') || lower.endsWith('.gltf');
  }

  /// Replaces the item at [i] of [list] with [next] — or takes it out.
  static List<T> _with<T>(List<T> list, int i, T? next) => [
    for (var k = 0; k < list.length; k++)
      if (k != i) list[k] else ?next,
  ];

  // ── States ───────────────────────────────────────────────────────────────

  Widget _state(AnimatorGraphSession s, AnimatorState state) {
    void update(AnimatorState next) => s.updateState(state.name, next);
    final numbers = _numbers(s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        animatorLabelled(
          'Name',
          _text(state.name, (v) => update(state.copyWith(name: v.trim()))),
        ),
        _check(
          'Empty: plays nothing (the layers below show)',
          state.empty,
          (v) => update(state.copyWith(empty: v)),
        ),
        if (!state.empty) ...[
          animatorLabelled(
            'Clip',
            AnimatorChoice<String>(
              value: state.clip,
              options: {'', ...clips, state.clip}.toList(),
              label: (c) => c.isEmpty ? 'same as the name' : clipLabel(c),
              onChanged: (c) => update(state.copyWith(clip: c)),
            ),
          ),
          _check(
            'Mirrored: left and right swapped (a 3-D model, by its rig)',
            state.mirror,
            (v) => update(state.copyWith(mirror: v)),
          ),
          animatorLabelled(
            'Speed',
            _number(
              state.speed,
              (v) => update(state.copyWith(speed: v)),
              atLeastZero: true,
            ),
          ),
          animatorLabelled(
            'Speed ×',
            AnimatorChoice<String>(
              value: state.speedParam,
              options: {'', ...numbers, state.speedParam}.toList(),
              label: (p) => p.isEmpty ? 'no parameter' : p,
              onChanged: (p) => update(state.copyWith(speedParam: p)),
            ),
          ),
          animatorLabelled(
            'Loops',
            AnimatorChoice<bool?>(
              value: state.loop,
              options: const [null, true, false],
              label: (v) => v == null
                  ? "the clip's own"
                  : v
                  ? 'yes'
                  : 'no — play once',
              onChanged: (v) => update(
                v == null
                    ? state.copyWith(clearLoop: true)
                    : state.copyWith(loop: v),
              ),
            ),
          ),
          animatorLabelled(
            'Starts at',
            Row(
              children: [
                _number(
                  state.cycleOffset,
                  (v) => update(state.copyWith(cycleOffset: v.clamp(0.0, 1.0))),
                  width: 54,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: AnimatorChoice<String>(
                    value: state.cycleOffsetParam,
                    options: {'', ...numbers, state.cycleOffsetParam}.toList(),
                    label: (p) => p.isEmpty ? 'or a parameter…' : p,
                    onChanged: (p) =>
                        update(state.copyWith(cycleOffsetParam: p)),
                  ),
                ),
              ],
            ),
          ),
        ],
        animatorLabelled(
          'Timeline',
          Tooltip(
            message:
                'A .timeline.json the Timeline Player of the entity plays on '
                'entering this state. Exit time then waits for the timeline.',
            waitDuration: const Duration(milliseconds: 600),
            child: _text(
              state.timeline,
              (v) => update(state.copyWith(timeline: v.trim())),
            ),
          ),
        ),
        animatorLabelled(
          'Tags',
          _text(
            state.tags.join(', '),
            (v) => update(
              state.copyWith(
                tags: [
                  for (final t in v.split(','))
                    if (t.trim().isNotEmpty) t.trim(),
                ],
              ),
            ),
            hint: 'attack, airborne — game code asks for these',
          ),
        ),
        if (!state.empty) ...[const SizedBox(height: 8), _blendTree(s, state)],
        eventsEditor(state, update),
        windowsEditor(state, update),
        _drivers(s, state, update),
        _behaviours(s, state, update),
        const SizedBox(height: 14),
        Row(
          children: [
            if (s.machine.entryName != state.name)
              EditorButton(
                label: 'Make entry',
                icon: Icons.login_rounded,
                onPressed: () => s.setEntry(state.name),
              )
            else
              Text('The entry state', style: animatorLabelStyle),
            const Spacer(),
            EditorButton(
              label: 'Delete',
              icon: Icons.delete_outline_rounded,
              kind: EditorButtonKind.danger,
              onPressed: () => s.removeState(state.name),
            ),
          ],
        ),
      ],
    );
  }

  /// A state's events, each a name and a moment of the clip; shared with
  /// the action editor, whose actions send them too.
  static Widget eventsEditor(
    AnimatorState state,
    void Function(AnimatorState) update,
  ) {
    final events = state.events;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'EVENTS — sent as the clip passes',
          addTip: 'Add an event: a footstep, the frame a hit lands',
          onAdd: () => update(
            state.copyWith(
              events: [
                ...events,
                const AnimatorEvent(name: 'event', at: 0.5),
              ],
            ),
          ),
        ),
        for (var i = 0; i < events.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Row(
              children: [
                Expanded(
                  child: _text(
                    events[i].name,
                    (v) => update(
                      state.copyWith(
                        events: _with(
                          events,
                          i,
                          events[i].copyWith(name: v.trim()),
                        ),
                      ),
                    ),
                    key: ValueKey('event-name-$i-${events[i].name}'),
                  ),
                ),
                const SizedBox(width: 4),
                _number(
                  events[i].at,
                  (v) => update(
                    state.copyWith(
                      events: _with(
                        events,
                        i,
                        events[i].copyWith(at: v.clamp(0.0, 1.0)),
                      ),
                    ),
                  ),
                  width: 50,
                  key: ValueKey('event-at-$i-${events[i].at}'),
                ),
                Tooltip(
                  message:
                      'Also a named signal: timelines and game code '
                      'listening by name hear it',
                  child: Checkbox(
                    visualDensity: VisualDensity.compact,
                    value: events[i].signal,
                    onChanged: (v) => update(
                      state.copyWith(
                        events: _with(
                          events,
                          i,
                          events[i].copyWith(signal: v ?? false),
                        ),
                      ),
                    ),
                  ),
                ),
                _remove(
                  () => update(state.copyWith(events: _with(events, i, null))),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// A state's windows, each a name and a stretch of the clip; shared with
  /// the action editor.
  static Widget windowsEditor(
    AnimatorState state,
    void Function(AnimatorState) update,
  ) {
    final windows = state.windows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'WINDOWS — open for a stretch',
          addTip:
              'Add a window: when a hit box is live, when a move can be '
              'cancelled',
          onAdd: () => update(
            state.copyWith(
              windows: [
                ...windows,
                const AnimatorWindow(name: 'window', from: 0.25, to: 0.75),
              ],
            ),
          ),
        ),
        for (var i = 0; i < windows.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Row(
              children: [
                Expanded(
                  child: _text(
                    windows[i].name,
                    (v) => update(
                      state.copyWith(
                        windows: _with(
                          windows,
                          i,
                          windows[i].copyWith(name: v.trim()),
                        ),
                      ),
                    ),
                    key: ValueKey('window-name-$i-${windows[i].name}'),
                  ),
                ),
                const SizedBox(width: 4),
                _number(
                  windows[i].from,
                  (v) => update(
                    state.copyWith(
                      windows: _with(
                        windows,
                        i,
                        windows[i].copyWith(from: v.clamp(0.0, 1.0)),
                      ),
                    ),
                  ),
                  width: 44,
                  key: ValueKey('window-from-$i-${windows[i].from}'),
                ),
                const SizedBox(width: 2),
                _number(
                  windows[i].to,
                  (v) => update(
                    state.copyWith(
                      windows: _with(
                        windows,
                        i,
                        windows[i].copyWith(to: v.clamp(0.0, 1.0)),
                      ),
                    ),
                  ),
                  width: 44,
                  key: ValueKey('window-to-$i-${windows[i].to}'),
                ),
                _remove(
                  () =>
                      update(state.copyWith(windows: _with(windows, i, null))),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _drivers(
    AnimatorGraphSession s,
    AnimatorState state,
    void Function(AnimatorState) update,
  ) {
    final params = s.graph.value.parameters;
    final drivers = state.drivers;
    void put(int i, AnimatorDriver next) =>
        update(state.copyWith(drivers: _with(drivers, i, next)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'DRIVERS — set parameters',
          addTip: params.isEmpty
              ? 'Add a parameter first'
              : 'Set a parameter as the state is entered or left',
          onAdd: params.isEmpty
              ? null
              : () => update(
                  state.copyWith(
                    drivers: [
                      ...drivers,
                      AnimatorDriver(parameter: params.first.name),
                    ],
                  ),
                ),
        ),
        for (var i = 0; i < drivers.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: AnimatorChoice<String>(
                        value: drivers[i].parameter,
                        options: {
                          for (final p in params) p.name,
                          drivers[i].parameter,
                        }.toList(),
                        label: (p) => p,
                        onChanged: (p) =>
                            put(i, drivers[i].copyWith(parameter: p)),
                      ),
                    ),
                    const SizedBox(width: 4),
                    SizedBox(
                      width: 80,
                      child: AnimatorChoice<AnimatorDriverOp>(
                        value: drivers[i].op,
                        options: AnimatorDriverOp.values,
                        label: (o) => switch (o) {
                          AnimatorDriverOp.set => 'set to',
                          AnimatorDriverOp.add => 'add',
                          AnimatorDriverOp.random => 'random',
                          AnimatorDriverOp.copy => 'copy',
                        },
                        onChanged: (o) => put(i, drivers[i].copyWith(op: o)),
                      ),
                    ),
                    _remove(
                      () => update(
                        state.copyWith(drivers: _with(drivers, i, null)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    if (drivers[i].op == AnimatorDriverOp.set ||
                        drivers[i].op == AnimatorDriverOp.add)
                      Expanded(
                        child: _text(
                          '${drivers[i].value}',
                          (v) => put(
                            i,
                            drivers[i].copyWith(
                              value: v.trim() == 'true'
                                  ? true
                                  : v.trim() == 'false'
                                  ? false
                                  : num.tryParse(v.trim()) ?? 0,
                            ),
                          ),
                          key: ValueKey('driver-value-$i-${drivers[i].value}'),
                        ),
                      )
                    else if (drivers[i].op == AnimatorDriverOp.random) ...[
                      Expanded(
                        child: _number(
                          drivers[i].min,
                          (v) => put(i, drivers[i].copyWith(min: v)),
                          key: ValueKey('driver-min-$i-${drivers[i].min}'),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Expanded(
                        child: _number(
                          drivers[i].max,
                          (v) => put(i, drivers[i].copyWith(max: v)),
                          key: ValueKey('driver-max-$i-${drivers[i].max}'),
                        ),
                      ),
                    ] else
                      Expanded(
                        child: AnimatorChoice<String>(
                          value: drivers[i].source,
                          options: {
                            for (final p in params) p.name,
                            drivers[i].source,
                          }.toList(),
                          label: (p) => p.isEmpty ? 'from…' : 'from $p',
                          onChanged: (p) =>
                              put(i, drivers[i].copyWith(source: p)),
                        ),
                      ),
                    const SizedBox(width: 4),
                    SizedBox(
                      width: 80,
                      child: AnimatorChoice<AnimatorDriverWhen>(
                        value: drivers[i].when,
                        options: AnimatorDriverWhen.values,
                        label: (w) => w == AnimatorDriverWhen.enter
                            ? 'on entering'
                            : 'on leaving',
                        onChanged: (w) => put(i, drivers[i].copyWith(when: w)),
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

  /// The game code a state runs ([AnimatorBehaviour]): each by id, with
  /// the settings it says it reads — a setting left at its default is not
  /// written.
  Widget _behaviours(
    AnimatorGraphSession s,
    AnimatorState state,
    void Function(AnimatorState) update,
  ) {
    final registry = s.behaviours;
    final ids = registry?.ids ?? const <String>[];
    final uses = state.behaviours;
    void put(int i, AnimatorStateBehaviour? next) =>
        update(state.copyWith(behaviours: _with(uses, i, next)));
    String label(String id) => registry?.of(id)?.label ?? id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'BEHAVIOURS — run game code',
          addTip: ids.isEmpty
              ? 'Run code this game registers (context.animatorBehaviours); '
                    'none is registered, so name one by its id'
              : 'Run code as the state is entered, played and left',
          onAdd: () => update(
            state.copyWith(
              behaviours: [
                ...uses,
                AnimatorStateBehaviour(id: ids.isEmpty ? '' : ids.first),
              ],
            ),
          ),
        ),
        for (var i = 0; i < uses.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ids.isEmpty
                          ? _text(
                              uses[i].id,
                              (v) => put(i, uses[i].copyWith(id: v.trim())),
                              hint: 'its id: platformer.lockMovement',
                              key: ValueKey('behaviour-$i-${uses[i].id}'),
                            )
                          : AnimatorChoice<String>(
                              value: uses[i].id,
                              options: [
                                ...ids,
                                if (!ids.contains(uses[i].id)) uses[i].id,
                              ],
                              label: label,
                              onChanged: (id) =>
                                  put(i, AnimatorStateBehaviour(id: id)),
                            ),
                    ),
                    if (uses[i].id.isNotEmpty &&
                        registry != null &&
                        registry.of(uses[i].id) == null)
                      Tooltip(
                        message: 'Nothing is registered as "${uses[i].id}"',
                        child: Icon(
                          Icons.warning_amber_rounded,
                          size: 14,
                          color: EditorTheme.warning,
                        ),
                      ),
                    _remove(() => put(i, null)),
                  ],
                ),
                if (registry?.of(uses[i].id) case final b?)
                  for (final p in b.params)
                    animatorLabelled(
                      p.name,
                      _behaviourParam(p, uses[i], (v) {
                        final params = {...uses[i].params};
                        if (v == null || v == p.defaultValue) {
                          params.remove(p.name);
                        } else {
                          params[p.name] = v;
                        }
                        put(i, uses[i].copyWith(params: params));
                      }, key: ValueKey('behaviour-$i-${p.name}')),
                    ),
              ],
            ),
          ),
      ],
    );
  }

  /// A field for the setting [p] of [use], by its kind.
  Widget _behaviourParam(
    AnimatorBehaviourParam p,
    AnimatorStateBehaviour use,
    ValueChanged<Object?> onChanged, {
    Key? key,
  }) {
    final value = use.params.containsKey(p.name)
        ? use.params[p.name]
        : p.defaultValue;
    final field = switch (p.kind.id) {
      'boolean' => _check(
        p.description.isEmpty ? 'on' : p.description,
        AnimatorParameter.asBool(value),
        onChanged,
      ),
      'integer' => _number(
        AnimatorParameter.asNumber(value),
        (v) => onChanged(v.round()),
        key: key,
      ),
      'decimal' => _number(
        AnimatorParameter.asNumber(value),
        (v) => onChanged(
          v.clamp(p.min ?? double.negativeInfinity, p.max ?? double.infinity),
        ),
        key: key,
      ),
      _ when p.options.isNotEmpty => AnimatorChoice<String>(
        value: value?.toString() ?? p.options.first,
        options: p.options,
        label: (o) => o,
        onChanged: onChanged,
      ),
      _ => _text(value?.toString() ?? '', onChanged, key: key),
    };
    return p.description.isEmpty || p.kind.id == 'boolean'
        ? field
        : Tooltip(message: p.description, child: field);
  }

  /// A state's blend tree: none (a button to add one), or its mode,
  /// parameters and motions.
  Widget _blendTree(AnimatorGraphSession s, AnimatorState state) {
    final tree = state.blend;
    if (tree == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message:
              'Play several clips weighted by a parameter: walk to run by '
              'speed. A sprite plays the heaviest; a 3-D model blends them.',
          waitDuration: const Duration(milliseconds: 600),
          child: TextButton(
            onPressed: () => s.addBlendTree(state),
            child: const Text('Blend by a parameter'),
          ),
        ),
      );
    }
    final numbers = _numbers(s);
    void update(AnimatorBlendTree next) =>
        s.updateState(state.name, state.copyWith(blend: next));
    final direct = tree.mode == AnimatorBlendMode.direct;
    final twoD = tree.isTwoD;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('BLEND TREE', style: animatorHeadingStyle),
        animatorLabelled(
          'Mode',
          AnimatorChoice<String>(
            value: direct
                ? 'direct'
                : !twoD
                ? '1d'
                : tree.mode == AnimatorBlendMode.inverseDistance
                ? '2d'
                : tree.mode.name,
            options: const [
              '1d',
              '2d',
              'simpleDirectional',
              'freeformDirectional',
              'freeformCartesian',
              'direct',
            ],
            label: (m) => switch (m) {
              '1d' => 'one parameter',
              '2d' => 'two parameters, by distance',
              'simpleDirectional' => '2-D: one motion a direction',
              'freeformDirectional' => '2-D: by direction and speed',
              'freeformCartesian' => '2-D: freeform',
              _ => 'direct: a parameter each',
            },
            onChanged: (m) => update(
              tree.copyWith(
                type: m == '1d' || m == 'direct'
                    ? AnimatorBlendType.oneD
                    : AnimatorBlendType.twoD,
                mode: switch (m) {
                  'simpleDirectional' => AnimatorBlendMode.simpleDirectional,
                  'freeformDirectional' =>
                    AnimatorBlendMode.freeformDirectional,
                  'freeformCartesian' => AnimatorBlendMode.freeformCartesian,
                  'direct' => AnimatorBlendMode.direct,
                  _ => AnimatorBlendMode.inverseDistance,
                },
                parameterY: tree.parameterY.isEmpty ? tree.parameter : null,
              ),
            ),
          ),
        ),
        if (!direct)
          animatorLabelled(
            twoD ? 'Across' : 'By',
            AnimatorChoice<String>(
              value: tree.parameter,
              options: {...numbers, tree.parameter}.toList(),
              label: (p) => p.isEmpty ? '(none)' : p,
              onChanged: (p) => update(tree.copyWith(parameter: p)),
            ),
          ),
        if (twoD)
          animatorLabelled(
            'Up',
            AnimatorChoice<String>(
              value: tree.parameterY,
              options: {...numbers, tree.parameterY}.toList(),
              label: (p) => p.isEmpty ? '(none)' : p,
              onChanged: (p) => update(tree.copyWith(parameterY: p)),
            ),
          ),
        if (tree.motions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: AnimatorBlendSpace(
              key: ValueKey('space-${state.name}'),
              tree: tree,
              onChanged: update,
            ),
          ),
        if (!tree.isTwoD && !direct && _isModel(s.graph.value.atlasPath))
          Align(
            alignment: Alignment.centerLeft,
            child: Tooltip(
              message:
                  "Set each motion's threshold to how fast its clip moves "
                  "the model's root (m/s): the speed parameter then picks "
                  'the clip whose feet keep to the ground.',
              waitDuration: const Duration(milliseconds: 500),
              child: TextButton(
                onPressed: () async {
                  final n = await s.thresholdsFromRootSpeed(state.name);
                  s.say(
                    n == 0
                        ? 'No clip of it moves the root.'
                        : 'Set $n thresholds from root speed.',
                  );
                },
                child: const Text('Thresholds from root speed'),
              ),
            ),
          ),
        for (var i = 0; i < tree.motions.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                Expanded(
                  child: tree.motions[i].tree != null
                      ? Text(
                          '⧉ nested tree · '
                          '${tree.motions[i].tree!.motions.length} motions',
                          style: animatorLabelStyle,
                        )
                      : AnimatorChoice<String>(
                          value: tree.motions[i].clip,
                          options: {...clips, tree.motions[i].clip}.toList(),
                          label: (c) => c.isEmpty ? '(no clip)' : clipLabel(c),
                          onChanged: (c) => update(
                            tree.copyWith(
                              motions: _with(
                                tree.motions,
                                i,
                                tree.motions[i].copyWith(clip: c),
                              ),
                            ),
                          ),
                        ),
                ),
                const SizedBox(width: 4),
                if (direct)
                  SizedBox(
                    width: 90,
                    child: AnimatorChoice<String>(
                      value: tree.motions[i].parameter,
                      options: {...numbers, tree.motions[i].parameter}.toList(),
                      label: (p) => p.isEmpty ? 'weight by…' : p,
                      onChanged: (p) => update(
                        tree.copyWith(
                          motions: _with(
                            tree.motions,
                            i,
                            tree.motions[i].copyWith(parameter: p),
                          ),
                        ),
                      ),
                    ),
                  )
                else if (!twoD)
                  _number(
                    tree.motions[i].threshold,
                    (x) => update(
                      tree.copyWith(
                        motions: _with(
                          tree.motions,
                          i,
                          tree.motions[i].copyWith(threshold: x),
                        ),
                      ),
                    ),
                    width: 54,
                  )
                else ...[
                  _number(
                    tree.motions[i].x,
                    (x) => update(
                      tree.copyWith(
                        motions: _with(
                          tree.motions,
                          i,
                          tree.motions[i].copyWith(x: x),
                        ),
                      ),
                    ),
                    width: 54,
                  ),
                  const SizedBox(width: 2),
                  _number(
                    tree.motions[i].y,
                    (y) => update(
                      tree.copyWith(
                        motions: _with(
                          tree.motions,
                          i,
                          tree.motions[i].copyWith(y: y),
                        ),
                      ),
                    ),
                    width: 54,
                  ),
                ],
                EditorIconButton(
                  icon: Icons.flip_rounded,
                  isActive: tree.motions[i].mirror,
                  tooltip: tree.motions[i].mirror
                      ? 'Mirrored: play it as made'
                      : 'Play it mirrored: left and right swapped',
                  onTap: () => update(
                    tree.copyWith(
                      motions: _with(
                        tree.motions,
                        i,
                        tree.motions[i].copyWith(
                          mirror: !tree.motions[i].mirror,
                        ),
                      ),
                    ),
                  ),
                ),
                EditorIconButton(
                  icon: Icons.close,
                  tooltip: 'Remove this motion',
                  onTap: () => update(
                    tree.copyWith(motions: _with(tree.motions, i, null)),
                  ),
                ),
              ],
            ),
          ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          children: [
            TextButton(
              onPressed: () => update(
                tree.copyWith(
                  motions: [
                    ...tree.motions,
                    AnimatorBlendMotion(clip: state.clipName),
                  ],
                ),
              ),
              child: const Text('Add motion'),
            ),
            TextButton(
              onPressed: () =>
                  s.updateState(state.name, state.copyWith(clearBlend: true)),
              child: Text(
                'Remove blend',
                style: TextStyle(color: EditorTheme.error),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ── Other nodes ──────────────────────────────────────────────────────────

  Widget _machine(AnimatorGraphSession s, AnimatorMachine sub) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      animatorLabelled(
        'Name',
        _text(sub.name, (v) => s.renameNode(sub.name, v.trim())),
      ),
      animatorLabelled(
        'Starts in',
        Text(
          sub.entryName.isEmpty ? '(nothing yet)' : sub.entryName,
          style: animatorBodyStyle,
        ),
      ),
      Text(
        '${sub.states.length} states, ${sub.machines.length} sub-machines. '
        'A wire into it enters it by its entry; a wire out of it is taken '
        'when it reaches its Exit.',
        style: animatorLabelStyle,
      ),
      const SizedBox(height: 14),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          EditorButton(
            label: 'Open',
            icon: Icons.subdirectory_arrow_right_rounded,
            kind: EditorButtonKind.primary,
            onPressed: () => s.enterMachine(sub.name),
          ),
          if (s.machine.entryName != sub.name)
            EditorButton(
              label: 'Make entry',
              icon: Icons.login_rounded,
              onPressed: () => s.setEntry(sub.name),
            ),
          EditorButton(
            label: 'Delete',
            icon: Icons.delete_outline_rounded,
            kind: EditorButtonKind.danger,
            onPressed: () => s.removeNodes({sub.name}),
          ),
        ],
      ),
    ],
  );

  Widget _conduit(AnimatorGraphSession s, String name) {
    final out = s.machine.transitionsFrom(name).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        animatorLabelled(
          'Name',
          _text(name, (v) => s.renameNode(name, v.trim())),
        ),
        Text(
          out == 0
              ? 'No way out yet: nothing passes through it. Draw wires out '
                    'of it, each with its conditions — the first that holds '
                    'is taken, at once.'
              : '$out ways out. Entering it tries them at once, by priority; '
                    'the way in is taken only if one holds.',
          style: animatorLabelStyle,
        ),
        _delete(() => s.removeNodes({name})),
      ],
    );
  }

  Widget _alias(AnimatorGraphSession s, AnimatorAlias alias) {
    final m = s.machine;
    final names = [
      for (final st in m.states) st.name,
      for (final sub in m.machines) sub.name,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        animatorLabelled(
          'Name',
          _text(alias.name, (v) => s.renameNode(alias.name, v.trim())),
        ),
        Text(
          'Its wires can leave any of the states it stands for, as Any '
          "State's leave any state.",
          style: animatorLabelStyle,
        ),
        _check(
          'Every state of this machine',
          alias.all,
          (v) => s.updateAlias(alias.name, alias.copyWith(all: v)),
        ),
        if (!alias.all)
          for (final n in names)
            _check(
              n,
              alias.states.contains(n),
              (v) => s.updateAlias(
                alias.name,
                alias.copyWith(
                  states: v
                      ? [...alias.states, n]
                      : [
                          for (final x in alias.states)
                            if (x != n) x,
                        ],
                ),
              ),
            ),
        _delete(() => s.removeNodes({alias.name})),
      ],
    );
  }

  Widget _comment(AnimatorGraphSession s, int index) {
    final c = s.machine.comments[index];
    const colours = [
      null,
      0xFF5FC4D6,
      0xFF7DE6B1,
      0xFFE8963C,
      0xFFE26A6A,
      0xFFB39DDB,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        animatorLabelled(
          'Text',
          _text(c.text, (v) => s.updateComment(index, c.copyWith(text: v))),
        ),
        animatorLabelled(
          'Colour',
          Wrap(
            spacing: 4,
            children: [
              for (final colour in colours)
                InkWell(
                  onTap: () => s.updateComment(
                    index,
                    colour == null
                        ? AnimatorComment(
                            text: c.text,
                            x: c.x,
                            y: c.y,
                            width: c.width,
                            height: c.height,
                          )
                        : c.copyWith(color: colour),
                  ),
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: Color(colour ?? 0xFF8A8F98),
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(
                        color: c.color == colour
                            ? EditorTheme.textPrimary
                            : EditorTheme.border,
                        width: c.color == colour ? 2 : 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        animatorLabelled(
          'Size',
          Row(
            children: [
              Expanded(
                child: _number(
                  c.width,
                  (v) => s.updateComment(index, c.copyWith(width: v)),
                  atLeastZero: true,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _number(
                  c.height,
                  (v) => s.updateComment(index, c.copyWith(height: v)),
                  atLeastZero: true,
                ),
              ),
            ],
          ),
        ),
        _delete(() => s.removeNodes(const {}, comments: {index})),
      ],
    );
  }

  // ── Transitions ──────────────────────────────────────────────────────────

  Widget _entry(AnimatorGraphSession s, int index) {
    final m = s.machine;
    final t = m.entryTransitions[index];
    final targets = [
      for (final st in m.states) st.name,
      for (final sub in m.machines) sub.name,
      for (final c in m.conduits) c.name,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Where the machine starts when these hold — before its entry '
          'state, "${m.entryName}".',
          style: animatorLabelStyle,
        ),
        animatorLabelled(
          'Starts in',
          AnimatorChoice<String>(
            value: t.to,
            options: {...targets, t.to}.toList(),
            label: (n) => n,
            onChanged: (n) => s.updateEntryTransition(index, t.copyWith(to: n)),
          ),
        ),
        _conditions(
          s,
          t.conditions,
          (c) => s.updateEntryTransition(index, t.copyWith(conditions: c)),
          key: 'entry$index',
        ),
        animatorLabelled(
          'Priority',
          SizedBox(
            height: 26,
            child: AnimatorTextField(
              value: '${t.priority}',
              accept: (v) => int.tryParse(v.trim()) != null,
              onSubmitted: (v) => s.updateEntryTransition(
                index,
                t.copyWith(priority: int.parse(v.trim())),
              ),
            ),
          ),
        ),
        _delete(() => s.removeEntryTransition(index)),
      ],
    );
  }

  Widget _transition(AnimatorGraphSession s, int index, AnimatorTransition t) {
    final m = s.machine;
    void update(AnimatorTransition next) => s.updateTransition(index, next);
    final to = t.toExit ? AnimatorGraphSelection.exitNode : t.to;
    final siblings = [
      for (var i = 0; i < m.transitions.length; i++)
        if (m.transitions[i].from == t.from &&
            (m.transitions[i].toExit
                    ? AnimatorGraphSelection.exitNode
                    : m.transitions[i].to) ==
                to)
          i,
    ];
    final global = t.isFromAny || m.aliasNamed(t.from) != null;
    final fromState = m.stateNamed(t.from);
    final toState = t.toExit ? null : m.stateAt(t.to);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatorTransitionTimeline(
          key: ValueKey('timeline-$index'),
          transition: t,
          fromName: t.isFromAny ? 'any state' : t.from,
          toName: t.toExit ? 'Exit' : t.to,
          fromLength: _lengthOf(s, fromState),
          toLength: _lengthOf(s, toState),
          onChanged: update,
        ),
        if (siblings.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${siblings.length} between these:',
                  style: animatorLabelStyle,
                ),
                for (var k = 0; k < siblings.length; k++)
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text('${k + 1}'),
                    selected: siblings[k] == index,
                    onSelected: (_) => s.select(
                      AnimatorGraphSelection.ofIndex(m, siblings[k]),
                    ),
                  ),
              ],
            ),
          ),
        _conditions(
          s,
          t.conditions,
          (c) => update(t.copyWith(conditions: c)),
          key: 't$index',
        ),
        const SizedBox(height: 8),
        _check(
          'Wait for the clip (exit time)',
          t.hasExitTime,
          (v) => update(t.copyWith(hasExitTime: v)),
        ),
        if (t.hasExitTime) ...[
          animatorLabelled(
            'How far, 0–1',
            _number(
              t.exitTime,
              (x) => update(t.copyWith(exitTime: x < 0 ? 0 : x)),
            ),
          ),
          _check(
            'At that moment of every pass (Unity), not once and held',
            t.exitEveryLoop,
            (v) => update(t.copyWith(exitEveryLoop: v)),
          ),
        ],
        const SizedBox(height: 6),
        animatorLabelled(
          'Blend',
          Row(
            children: [
              Expanded(
                child: Tooltip(
                  message:
                      'How long the old state fades into the new one. A 3-D '
                      'model crossfades; a sprite always cuts.',
                  waitDuration: const Duration(milliseconds: 600),
                  child: _number(
                    t.duration,
                    (d) => update(t.copyWith(duration: d)),
                    atLeastZero: true,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 96,
                child: AnimatorChoice<AnimatorDurationMode>(
                  value: t.durationMode,
                  options: AnimatorDurationMode.values,
                  label: (d) => d == AnimatorDurationMode.seconds
                      ? 'seconds'
                      : 'of the clip',
                  onChanged: (d) => update(t.copyWith(durationMode: d)),
                ),
              ),
            ],
          ),
        ),
        animatorLabelled(
          'Curve',
          AnimatorChoice<AnimatorCurve>(
            value: t.curve,
            options: AnimatorCurve.values,
            label: (c) => switch (c) {
              AnimatorCurve.linear => 'even',
              AnimatorCurve.easeIn => 'slow at first',
              AnimatorCurve.easeOut => 'slow at the end',
              AnimatorCurve.easeInOut => 'slow at both ends',
            },
            onChanged: (c) => update(t.copyWith(curve: c)),
          ),
        ),
        animatorLabelled(
          'Start at',
          Tooltip(
            message: 'Where in its clip the new state starts, 0–1.',
            waitDuration: const Duration(milliseconds: 600),
            child: _number(
              t.offset,
              (v) => update(t.copyWith(offset: v.clamp(0.0, 1.0))),
            ),
          ),
        ),
        animatorLabelled(
          'Cut in by',
          AnimatorChoice<AnimatorInterruption>(
            value: t.interruption,
            options: AnimatorInterruption.values,
            label: (i) => switch (i) {
              AnimatorInterruption.legacy => "the new state's (default)",
              AnimatorInterruption.none => 'nothing',
              AnimatorInterruption.current => "the old state's",
              AnimatorInterruption.next => "the new state's",
              AnimatorInterruption.currentThenNext => 'old, then new',
              AnimatorInterruption.nextThenCurrent => 'new, then old',
            },
            onChanged: (i) => update(t.copyWith(interruption: i)),
          ),
        ),
        if (t.interruption == AnimatorInterruption.current ||
            t.interruption == AnimatorInterruption.currentThenNext ||
            t.interruption == AnimatorInterruption.nextThenCurrent)
          _check(
            "Only the old state's wires tried before this one",
            t.orderedInterruption,
            (v) => update(t.copyWith(orderedInterruption: v)),
          ),
        if (global)
          _check(
            'May start the state it is in again',
            t.canTransitionToSelf,
            (v) => update(t.copyWith(canTransitionToSelf: v)),
          ),
        animatorLabelled(
          'Priority',
          SizedBox(
            height: 26,
            child: AnimatorTextField(
              value: '${t.priority}',
              accept: (v) => int.tryParse(v.trim()) != null,
              onSubmitted: (v) =>
                  update(t.copyWith(priority: int.parse(v.trim()))),
            ),
          ),
        ),
        _check('Mute: never taken', t.mute, (v) => update(t.copyWith(mute: v))),
        _check(
          'Solo: while any is, only solo wires are taken',
          t.solo,
          (v) => update(t.copyWith(solo: v)),
        ),
        _delete(() => s.removeTransition(index)),
      ],
    );
  }

  Widget _conditions(
    AnimatorGraphSession s,
    List<AnimatorCondition> conditions,
    void Function(List<AnimatorCondition>) onChanged, {
    required String key,
  }) {
    final params = s.graph.value.parameters;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'CONDITIONS — all must hold',
          addTip: params.isEmpty ? 'Add a parameter first' : 'Add a condition',
          onAdd: params.isEmpty
              ? null
              : () => onChanged([
                  ...conditions,
                  s.defaultConditionFor(params.first),
                ]),
        ),
        for (var i = 0; i < conditions.length; i++)
          _condition(
            s,
            conditions[i],
            (next) => onChanged(_with(conditions, i, next)),
            key: '$key:$i',
          ),
        if (conditions.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text('None.', style: animatorLabelStyle),
          ),
      ],
    );
  }

  Widget _condition(
    AnimatorGraphSession s,
    AnimatorCondition c,
    void Function(AnimatorCondition? next) replace, {
    required String key,
  }) {
    final g = s.graph.value;
    final type = g.parameterNamed(c.parameter)?.type;
    final isNumber =
        type == AnimatorParameterType.float ||
        type == AnimatorParameterType.int;
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: AnimatorChoice<String>(
              value: c.parameter,
              options: {
                for (final p in g.parameters) p.name,
                c.parameter,
              }.toList(),
              label: (n) => n,
              onChanged: (n) {
                final p = g.parameterNamed(n);
                if (p != null) replace(s.defaultConditionFor(p));
              },
            ),
          ),
          if (isNumber) ...[
            const SizedBox(width: 4),
            SizedBox(
              width: 48,
              child: AnimatorChoice<AnimatorOp>(
                value: c.op,
                options: AnimatorOp.values,
                label: (o) => o.symbol,
                onChanged: (o) => replace(
                  AnimatorCondition(
                    parameter: c.parameter,
                    op: o,
                    value: c.value,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              flex: 3,
              child: SizedBox(
                height: 26,
                child: AnimatorTextField(
                  key: ValueKey('c:$key:${c.value}'),
                  value: '${c.value}',
                  // A whole number stays one; what is not a number a file
                  // can hold puts back the value that was there.
                  accept: isFiniteNumber,
                  onSubmitted: (v) => replace(
                    AnimatorCondition(
                      parameter: c.parameter,
                      op: c.op,
                      value: num.parse(v.trim()),
                    ),
                  ),
                ),
              ),
            ),
          ] else if (type == AnimatorParameterType.bool) ...[
            const SizedBox(width: 4),
            Expanded(
              flex: 3,
              child: AnimatorChoice<bool>(
                value: c.value == true,
                options: const [true, false],
                label: (v) => v ? 'is true' : 'is false',
                onChanged: (v) => replace(
                  AnimatorCondition(parameter: c.parameter, value: v),
                ),
              ),
            ),
          ] else
            Expanded(
              flex: 3,
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text('is set', style: animatorLabelStyle),
              ),
            ),
          _remove(() => replace(null)),
        ],
      ),
    );
  }
}

/// The top of the inspector: what kind of thing is selected, and its name,
/// by an icon in its kind's colour.
class _Header extends StatelessWidget {
  const _Header(this.kind, this.title, this.icon, this.color, {this.note});

  /// `STATE`, `TRANSITION`…
  final String kind;

  /// Its name — a transition's ends.
  final String title;
  final IconData icon;
  final Color color;

  /// A word beside the kind: `entry`, `muted`; none when null.
  final String? note;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(
          color: EditorTheme.textPrimary.withValues(alpha: 0.07),
        ),
      ),
    ),
    child: Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Icon(icon, size: 16, color: color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(kind, style: animatorHeadingStyle),
                  if (note != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      note!,
                      style: animatorLabelStyle.copyWith(color: color),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: EditorTheme.textPrimary,
                  fontSize: EditorMetrics.fontTitle,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// A clip key as a person reads it: `walk · mannequin.glb` for another
/// model's clip.
@internal
String clipLabel(String key) {
  final ref = ClipRef.parse(key);
  return ref.isExternal ? '${ref.clip} · ${ref.source.split('/').last}' : key;
}
