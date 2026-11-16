import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:meta/meta.dart' show internal;

import '../session/session.dart';
import 'animator_fields.dart';

/// The graph's parameters: each one's type, name, starting value and
/// binding, two rows a parameter — Unity's Parameters tab.
@internal
class AnimatorParametersPanel extends StatelessWidget {
  const AnimatorParametersPanel({super.key, required this.session});

  /// The graph whose parameters these are.
  final AnimatorGraphSession session;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final parameters = s.graph.value.parameters;
    return ColoredBox(
      color: EditorTheme.menuBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 4, 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    parameters.isEmpty
                        ? 'No parameters'
                        : parameters.length == 1
                        ? '1 parameter'
                        : '${parameters.length} parameters',
                    style: animatorLabelStyle,
                  ),
                ),
                Builder(
                  builder: (anchor) => EditorIconButton(
                    icon: Icons.add,
                    tooltip: 'New parameter',
                    onTap: () async {
                      final type =
                          await showEditorMenuBelow<AnimatorParameterType>(
                            anchor,
                            [
                              for (final t in AnimatorParameterType.values)
                                editorMenuItem(
                                  t,
                                  _TypeBadge.nameOf(t),
                                  icon: _TypeBadge.iconOf(t),
                                  color: _TypeBadge.colorOf(t),
                                ),
                            ],
                          );
                      if (type != null) s.addParameter(type: type);
                    },
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: parameters.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Parameters are what transitions test: a speed, '
                      'whether the character is on the ground, a "jumped" '
                      'trigger. Bind one to the entity and it fills itself '
                      'in; otherwise the game sets it.',
                      style: animatorLabelStyle,
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                    children: [
                      for (final p in parameters)
                        _ParameterCard(session: s, parameter: p),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// A parameter's type as a coloured letter — F, I, B, T — pressed to
/// change it.
class _TypeBadge extends StatelessWidget {
  const _TypeBadge({required this.type, required this.onChanged});

  final AnimatorParameterType type;
  final ValueChanged<AnimatorParameterType> onChanged;

  static Color colorOf(AnimatorParameterType t) => switch (t) {
    AnimatorParameterType.float => const Color(0xFF7FB2FF),
    AnimatorParameterType.int => const Color(0xFF8FD48A),
    AnimatorParameterType.bool => const Color(0xFFF2B866),
    AnimatorParameterType.trigger => const Color(0xFFE88FB4),
  };

  static IconData iconOf(AnimatorParameterType t) => switch (t) {
    AnimatorParameterType.float => Icons.linear_scale_rounded,
    AnimatorParameterType.int => Icons.pin_outlined,
    AnimatorParameterType.bool => Icons.toggle_on_outlined,
    AnimatorParameterType.trigger => Icons.bolt_rounded,
  };

  static String nameOf(AnimatorParameterType t) => switch (t) {
    AnimatorParameterType.float => 'Float — a number',
    AnimatorParameterType.int => 'Int — a whole number',
    AnimatorParameterType.bool => 'Bool — on or off',
    AnimatorParameterType.trigger => 'Trigger — fired once',
  };

  @override
  Widget build(BuildContext context) {
    final color = colorOf(type);
    return Builder(
      builder: (anchor) => Tooltip(
        message: '${type.name} — press to change the type',
        waitDuration: const Duration(milliseconds: 500),
        child: InkWell(
          borderRadius: BorderRadius.circular(5),
          onTap: () async {
            final picked =
                await showEditorMenuBelow<AnimatorParameterType>(anchor, [
                  for (final t in AnimatorParameterType.values)
                    editorMenuItem(
                      t,
                      nameOf(t),
                      icon: t == type ? Icons.check : iconOf(t),
                      color: colorOf(t),
                    ),
                ]);
            if (picked != null && picked != type) onChanged(picked);
          },
          child: Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: color.withValues(alpha: 0.55)),
            ),
            child: Text(
              type.name[0].toUpperCase(),
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ParameterCard extends StatelessWidget {
  const _ParameterCard({required this.session, required this.parameter});

  final AnimatorGraphSession session;
  final AnimatorParameter parameter;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final p = parameter;
    final bindings = ['', ...s.bindings.ids];
    final bound = p.binding != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(6, 6, 2, 6),
      decoration: BoxDecoration(
        color: EditorTheme.panelRaised,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: EditorTheme.textPrimary.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              _TypeBadge(
                type: p.type,
                onChanged: (t) => s.changeParameterType(p.name, t),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SizedBox(
                  height: 26,
                  child: AnimatorTextField(
                    key: ValueKey('p:${p.name}'),
                    value: p.name,
                    onSubmitted: (v) =>
                        s.updateParameter(p.name, p.copyWith(name: v.trim())),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              _DefaultField(session: s, parameter: p),
              EditorIconButton(
                icon: Icons.close,
                tooltip: 'Remove (and its conditions)',
                onTap: () => s.removeParameter(p.name),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Padding(
            padding: const EdgeInsets.only(left: 30, right: 4),
            child: AnimatorChoice<String>(
              value: p.binding ?? '',
              options: bindings,
              icon: bound ? Icons.link_rounded : Icons.code_rounded,
              tooltip: bound
                  ? 'Filled in from the entity each frame'
                  : 'Set by game code (animator.set…)',
              label: (b) => b.isEmpty ? 'set by the game' : 'bound to $b',
              onChanged: (b) => s.updateParameter(
                p.name,
                b.isEmpty
                    ? p.copyWith(clearBinding: true)
                    : p.copyWith(binding: b),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a parameter starts at: a number for a number, a switch for a bool
/// or a trigger.
class _DefaultField extends StatelessWidget {
  const _DefaultField({required this.session, required this.parameter});

  final AnimatorGraphSession session;
  final AnimatorParameter parameter;

  @override
  Widget build(BuildContext context) {
    final p = parameter;
    final start = p.initialValue;
    if (start is bool) {
      return Tooltip(
        message: 'What it starts at',
        waitDuration: const Duration(milliseconds: 500),
        child: EditorToggle(
          value: start,
          label: 'Starts on',
          onChanged: (v) =>
              session.setParameterDefault(p.name, v ? true : null),
        ),
      );
    }
    return Tooltip(
      message: 'What it starts at',
      waitDuration: const Duration(milliseconds: 500),
      child: SizedBox(
        width: 52,
        height: 26,
        child: AnimatorTextField.number(
          key: ValueKey('d:${p.name}:$start'),
          value: '$start',
          onNumber: (v) => session.setParameterDefault(
            p.name,
            v == 0
                ? null
                : p.type == AnimatorParameterType.int
                ? v.truncate()
                : v,
          ),
        ),
      ),
    );
  }
}
