/// The fields the animator's panels are built from: a typed field, a
/// choice, a labelled row — in the editor's look.
library;

import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:meta/meta.dart' show internal;

/// Whether [text] reads as a number a file can hold — not `Infinity`,
/// `NaN` or `1e400`, which read as numbers but no JSON can store — and,
/// with [atLeastZero], not below 0.
@internal
bool isFiniteNumber(String text, {bool atLeastZero = false}) {
  final v = double.tryParse(text.trim());
  return v != null && v.isFinite && (!atLeastZero || v >= 0);
}

/// A one-line field, kept on Enter or on leaving it — Tab, a click
/// elsewhere — as every typed field in the editor is; Esc puts back what
/// was there. Text [accept] refuses is not kept: the field shows what it
/// had again.
@internal
class AnimatorTextField extends StatelessWidget {
  const AnimatorTextField({
    super.key,
    required this.value,
    required this.onSubmitted,
    this.hint,
    this.accept,
  });

  /// The text shown.
  final String value;

  /// What the field says while empty.
  final String? hint;

  /// Called with the text kept.
  final ValueChanged<String> onSubmitted;

  /// Whether typed text may be kept; any text when null.
  final bool Function(String text)? accept;

  /// A field for a number a file can hold ([isFiniteNumber]): what is not
  /// one puts back the number that was there.
  factory AnimatorTextField.number({
    Key? key,
    required String value,
    required ValueChanged<double> onNumber,
    bool atLeastZero = false,
  }) => AnimatorTextField(
    key: key,
    value: value,
    accept: (t) => isFiniteNumber(t, atLeastZero: atLeastZero),
    onSubmitted: (t) => onNumber(double.parse(t.trim())),
  );

  @override
  Widget build(BuildContext context) => CommitTextField(
    value: value,
    onCommit: onSubmitted,
    accept: accept,
    style: animatorBodyStyle,
    decoration: editorFieldDecoration(
      hint: hint,
      contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
    ),
  );
}

/// A drop-down of [options], showing [value].
@internal
class AnimatorChoice<T> extends StatelessWidget {
  const AnimatorChoice({
    super.key,
    required this.value,
    required this.options,
    required this.label,
    required this.onChanged,
    this.icon,
    this.tooltip,
  });

  /// An icon before what it shows; none when null.
  final IconData? icon;

  /// Said on a hover; nothing when null.
  final String? tooltip;

  /// The option shown.
  final T value;

  /// What can be picked, in order.
  final List<T> options;

  /// How an option reads.
  final String Function(T) label;

  /// Called with the option picked.
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
    tooltip: tooltip ?? '',
    color: EditorTheme.panelRaised,
    padding: EdgeInsets.zero,
    onSelected: onChanged,
    itemBuilder: (context) => [
      for (final o in options)
        PopupMenuItem(
          value: o,
          height: 28,
          child: Text(label(o), style: animatorBodyStyle),
        ),
    ],
    child: Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: EditorTheme.surfaceDarker,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: EditorTheme.borderStrong),
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: EditorTheme.textSecondary),
            const SizedBox(width: 5),
          ],
          Expanded(
            child: Text(
              label(value),
              overflow: TextOverflow.ellipsis,
              style: animatorBodyStyle,
            ),
          ),
          Icon(Icons.arrow_drop_down, size: 14, color: EditorTheme.textMuted),
        ],
      ),
    ),
  );
}

/// A switch with what it switches before it, the whole row pressable:
/// the panels' on-or-off settings.
@internal
class AnimatorToggleRow extends StatelessWidget {
  const AnimatorToggleRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.tooltip,
  });

  /// What it switches.
  final String label;

  /// Whether it is on.
  final bool value;

  /// Called with the flipped value.
  final ValueChanged<bool> onChanged;

  /// More on what it does, on a hover; none when null.
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final row = InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: animatorBodyStyle.copyWith(
                  color: value
                      ? EditorTheme.textPrimary
                      : EditorTheme.textSecondary,
                ),
              ),
            ),
            EditorToggle(value: value, onChanged: onChanged, label: label),
          ],
        ),
      ),
    );
    if (tooltip == null) return row;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: row,
    );
  }
}

/// The caption that starts a group of a panel — `CONDITIONS — all must
/// hold` — over a hairline, with an Add button at its right when [onAdd]
/// is given.
@internal
class AnimatorHeading extends StatelessWidget {
  const AnimatorHeading(
    this.text, {
    super.key,
    this.onAdd,
    this.addTip,
    this.first = false,
  });

  /// The caption, as it is shown.
  final String text;

  /// Adds one to the group; no button when null.
  final VoidCallback? onAdd;

  /// The Add button's tooltip.
  final String? addTip;

  /// Whether it opens the panel: no line above it.
  final bool first;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: first ? 0 : 12, bottom: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!first) ...[
          Container(
            height: 1,
            color: EditorTheme.textPrimary.withValues(alpha: 0.07),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(child: Text(text, style: animatorHeadingStyle)),
            if (onAdd != null)
              EditorIconButton(
                icon: Icons.add,
                tooltip: addTip ?? 'Add',
                onTap: onAdd,
              ),
          ],
        ),
      ],
    ),
  );
}

/// The colours the Animator marks its kinds of node with, Unity's where
/// Unity has one: the entry state orange, Entry green, Any State teal,
/// Exit red; a blend tree violet, a sub-machine blue, a conduit yellow.
@internal
abstract final class AnimatorColors {
  static const Color state = Color(0xFF4F8EDB);
  static const Color entryState = Color(0xFFE8963C);
  static const Color entry = Color(0xFF7DE6B1);
  static const Color any = Color(0xFF5FC4D6);
  static const Color exit = Color(0xFFE26A6A);
  static const Color solo = Color(0xFFF5D76E);
  static const Color live = Color(0xFF7DE6B1);
  static const Color blend = Color(0xFFB39DDB);
  static const Color machine = Color(0xFF9AA5B8);
  static const Color conduit = Color(0xFFF5D76E);
}

/// A button with an icon and a word, lit while [active]: a mode the
/// window is in — Simulate.
@internal
class AnimatorPillButton extends StatelessWidget {
  const AnimatorPillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback? onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final accent = EditorTheme.accent;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: Material(
        color: active ? accent.withValues(alpha: 0.18) : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: BorderSide(
            color: active
                ? accent.withValues(alpha: 0.8)
                : EditorTheme.textPrimary.withValues(alpha: 0.14),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 14,
                  color: active ? accent : EditorTheme.textSecondary,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: animatorBodyStyle.copyWith(
                    fontWeight: FontWeight.w600,
                    color: active
                        ? EditorTheme.textPrimary
                        : EditorTheme.textSecondary,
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

/// [base] with the Animator's panels' buttons: text buttons at the
/// panels' size and weight in the accent, not Material's large ones.
@internal
ThemeData animatorPanelTheme(ThemeData base) {
  // The base theme's family and the panels' size: a style with no family
  // falls to the engine's default face, not the theme's.
  final label = (base.textTheme.labelLarge ?? const TextStyle()).copyWith(
    fontSize: 11.5,
    fontWeight: FontWeight.w600,
  );
  return base.copyWith(
    visualDensity: VisualDensity.compact,
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: EditorTheme.primaryBright,
        minimumSize: const Size(0, 28),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: label,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: EditorTheme.textPrimary,
        minimumSize: const Size(0, 28),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: label,
        side: BorderSide(
          color: EditorTheme.textPrimary.withValues(alpha: 0.18),
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
    ),
  );
}

/// [child] with [label] before it, in a column of such rows.
@internal
Widget animatorLabelled(String label, Widget child) => Padding(
  padding: const EdgeInsets.only(bottom: 6),
  child: Row(
    children: [
      SizedBox(width: 80, child: Text(label, style: animatorLabelStyle)),
      Expanded(child: child),
    ],
  ),
);

/// A caption over a group in a panel: `BLEND TREE`, `CONDITIONS`.
@internal
TextStyle get animatorHeadingStyle => TextStyle(
  color: EditorTheme.textMuted,
  fontSize: EditorMetrics.fontCaption,
  fontWeight: FontWeight.w700,
  letterSpacing: 0.6,
);

/// A label, a hint: text that stays in the background.
@internal
TextStyle get animatorLabelStyle =>
    TextStyle(color: EditorTheme.textMuted, fontSize: EditorMetrics.fontLabel);

/// A name, a value.
@internal
TextStyle get animatorBodyStyle =>
    TextStyle(color: EditorTheme.textPrimary, fontSize: EditorMetrics.fontBody);
