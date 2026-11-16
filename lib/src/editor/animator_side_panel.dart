import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:meta/meta.dart' show internal;

import '../session/session.dart';
import 'animator_fields.dart';
import 'animator_machine_view.dart';
import 'animator_parameters_panel.dart';

/// The Animator's left column: the graph's layers, its parameters, and the
/// clips its source offers, a tab each — Unity's Layers and Parameters.
@internal
class AnimatorSidePanel extends StatefulWidget {
  const AnimatorSidePanel({super.key, required this.session});

  /// What is edited.
  final AnimatorGraphSession session;

  @override
  State<AnimatorSidePanel> createState() => _AnimatorSidePanelState();
}

class _AnimatorSidePanelState extends State<AnimatorSidePanel> {
  int _tab = 1;

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final g = s.graph.value;
    Widget tab(int i, String label, IconData icon, int count, int flex) {
      final on = _tab == i;
      return Expanded(
        flex: flex,
        child: InkWell(
          onTap: () => setState(() => _tab = i),
          child: Container(
            height: 34,
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: on
                      ? EditorTheme.accent
                      : EditorTheme.textPrimary.withValues(alpha: 0.07),
                  width: on ? 2 : 1,
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 13,
                  color: on ? EditorTheme.accent : EditorTheme.textMuted,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: animatorBodyStyle.copyWith(
                      fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                      color: on
                          ? EditorTheme.textPrimary
                          : EditorTheme.textSecondary,
                    ),
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(
                      color: EditorTheme.textPrimary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$count',
                      style: animatorLabelStyle.copyWith(fontSize: 9.5),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return ColoredBox(
      color: EditorTheme.menuBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              tab(0, 'Layers', Icons.layers_outlined, g.layers.length + 1, 5),
              tab(1, 'Parameters', Icons.tune_rounded, g.parameters.length, 7),
              tab(2, 'Clips', Icons.movie_outlined, s.clips.value.length, 5),
            ],
          ),
          Expanded(
            child: switch (_tab) {
              0 => AnimatorLayersPanel(session: s),
              1 => AnimatorParametersPanel(session: s),
              _ => AnimatorClipsPanel(session: s),
            },
          ),
        ],
      ),
    );
  }
}

/// The graph's layers, base first: which one the canvas shows, and each
/// upper layer's weight, blending and mask.
@internal
class AnimatorLayersPanel extends StatelessWidget {
  const AnimatorLayersPanel({super.key, required this.session});

  /// What is edited.
  final AnimatorGraphSession session;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final g = s.graph.value;
    final layers = g.allLayers;
    final shown = s.focus.value.layer;
    final numbers = [
      for (final p in g.parameters)
        if (p.type == AnimatorParameterType.float ||
            p.type == AnimatorParameterType.int)
          p.name,
    ];
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        for (var i = 0; i < layers.length; i++)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(8, 4, 4, 8),
            decoration: BoxDecoration(
              color: i == shown
                  ? Color.alphaBlend(
                      EditorTheme.accent.withValues(alpha: 0.08),
                      EditorTheme.panelRaised,
                    )
                  : EditorTheme.panelRaised,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: i == shown
                    ? EditorTheme.accent.withValues(alpha: 0.8)
                    : EditorTheme.textPrimary.withValues(alpha: 0.06),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      layers[i].slot
                          ? Icons.movie_filter_outlined
                          : Icons.layers_outlined,
                      size: 13,
                      color: i == shown
                          ? EditorTheme.accent
                          : EditorTheme.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: InkWell(
                        onTap: () => s.goTo(AnimatorFocus(layer: i)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            layers[i].name,
                            style: animatorBodyStyle.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (i > 1)
                      EditorIconButton(
                        icon: Icons.arrow_upward_rounded,
                        tooltip: 'Move down, under the one below',
                        onTap: () => s.moveLayer(i, i - 1),
                      ),
                    if (i > 0 && i < layers.length - 1)
                      EditorIconButton(
                        icon: Icons.arrow_downward_rounded,
                        tooltip: 'Move up, over the one above',
                        onTap: () => s.moveLayer(i, i + 1),
                      ),
                    if (i > 0)
                      EditorIconButton(
                        icon: Icons.delete_outline,
                        tooltip: 'Delete this layer',
                        onTap: () => s.removeLayer(i),
                      ),
                  ],
                ),
                if (i == 0)
                  Text(
                    'Under every other layer, always whole.',
                    style: animatorLabelStyle,
                  )
                else
                  _layer(s, i, layers[i], numbers),
              ],
            ),
          ),
        TextButton.icon(
          onPressed: s.addLayer,
          icon: const Icon(Icons.add, size: 16),
          label: const Text('Add layer'),
        ),
        _rootMotion(s),
        Padding(
          padding: const EdgeInsets.all(4),
          child: Text(
            'A layer runs a machine of its own over the ones below it: an '
            'upper-body strike over a run (a mask of bones), a breath added '
            'over anything (additive). In an empty state it shows nothing, '
            'so the layers below show through. A sprite shows the topmost '
            'layer that plays something.',
            style: animatorLabelStyle,
          ),
        ),
      ],
    );
  }

  /// Whether the graph's 3-D clips move the character, from which bone,
  /// and how much of its travel.
  Widget _rootMotion(AnimatorGraphSession s) {
    final g = s.graph.value;
    final root = g.rootMotion;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AnimatorHeading('ROOT MOTION — 3-D'),
          AnimatorToggleRow(
            label: 'The clips move the character',
            value: root != null,
            onChanged: (on) => s.apply(
              on
                  ? g.copyWith(rootMotion: const AnimatorRootMotion())
                  : g.copyWith(clearRootMotion: true),
            ),
          ),
          if (root != null) ...[
            animatorLabelled(
              'Bone',
              SizedBox(
                height: 26,
                child: AnimatorTextField(
                  key: ValueKey('root-bone-${root.bone}'),
                  value: root.bone,
                  hint: "the skeleton's root",
                  onSubmitted: (v) => s.apply(
                    g.copyWith(rootMotion: root.copyWith(bone: v.trim())),
                  ),
                ),
              ),
            ),
            animatorLabelled(
              'Moves',
              AnimatorChoice<AnimatorRootMotionMode>(
                value: root.mode,
                options: AnimatorRootMotionMode.values,
                label: (m) => m == AnimatorRootMotionMode.horizontal
                    ? 'along the ground'
                    : 'every way (climbs)',
                onChanged: (m) =>
                    s.apply(g.copyWith(rootMotion: root.copyWith(mode: m))),
              ),
            ),
            Text(
              "An animator moves its entity by them with Root motion on "
              '(the Animator component); the preview shows the travel.',
              style: animatorLabelStyle,
            ),
          ],
        ],
      ),
    );
  }

  Widget _layer(
    AnimatorGraphSession s,
    int i,
    AnimatorLayer l,
    List<String> numbers,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      animatorLabelled(
        'Name',
        SizedBox(
          height: 26,
          child: AnimatorTextField(
            value: l.name,
            onSubmitted: (v) => s.updateLayer(i, l.copyWith(name: v.trim())),
          ),
        ),
      ),
      animatorLabelled(
        'Weight',
        Row(
          children: [
            SizedBox(
              width: 54,
              height: 26,
              child: AnimatorTextField.number(
                value: '${l.weight}',
                atLeastZero: true,
                onNumber: (w) =>
                    s.updateLayer(i, l.copyWith(weight: w.clamp(0.0, 1.0))),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: AnimatorChoice<String>(
                value: l.weightParam,
                options: {'', ...numbers, l.weightParam}.toList(),
                label: (p) => p.isEmpty ? 'or a parameter…' : p,
                onChanged: (p) => s.updateLayer(i, l.copyWith(weightParam: p)),
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: AnimatorToggleRow(
          label: 'A slot for actions (montages)',
          tooltip:
              'A slot runs no states: it plays the actions game code starts '
              'on it (animator.playAction), over the layers below.',
          value: l.slot,
          onChanged: (on) => s.updateLayer(i, l.copyWith(slot: on)),
        ),
      ),
      animatorLabelled(
        'Blending',
        AnimatorChoice<AnimatorLayerBlending>(
          value: l.blending,
          options: AnimatorLayerBlending.values,
          label: (b) => b == AnimatorLayerBlending.override
              ? 'over what is below'
              : 'added to what is below (3-D)',
          onChanged: (b) => s.updateLayer(i, l.copyWith(blending: b)),
        ),
      ),
      animatorLabelled(
        'Mask file',
        Row(
          children: [
            Expanded(
              child: AnimatorChoice<String>(
                value: l.mask.asset,
                options: {'', ...s.maskFiles.value, l.mask.asset}.toList(),
                label: (p) =>
                    p.isEmpty ? 'none: the bones below' : p.split('/').last,
                tooltip:
                    'A bone mask file (.bonemask.json): weights per bone, '
                    'body parts that fit every humanoid.',
                onChanged: (p) => s.updateLayer(
                  i,
                  l.copyWith(mask: l.mask.copyWith(asset: p)),
                ),
              ),
            ),
            const SizedBox(width: 4),
            AnimatorPillButton(
              icon: Icons.brush_outlined,
              label: l.mask.asset.isEmpty ? 'New…' : 'Edit…',
              tooltip: l.mask.asset.isEmpty
                  ? 'Make a bone mask in Rig Studio'
                  : 'Edit ${l.mask.asset.split('/').last} in Rig Studio',
              onTap: () {
                final open = s.editMask;
                final asset = l.mask.asset;
                if (open == null || !open(asset.isEmpty ? null : asset)) {
                  s.say(
                    'Bone masks are made in Rig Studio: add it from the '
                    'Asset Store.',
                  );
                }
              },
            ),
          ],
        ),
      ),
      if (l.mask.asset.isEmpty) ...[
        animatorLabelled(
          'Bones',
          SizedBox(
            height: 26,
            child: AnimatorTextField(
              value: l.mask.bones.join(', '),
              hint: 'every bone; or spine, neck…',
              onSubmitted: (v) => s.updateLayer(
                i,
                l.copyWith(
                  mask: l.mask.copyWith(
                    bones: [
                      for (final b in v.split(','))
                        if (b.trim().isNotEmpty) b.trim(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (l.mask.bones.isNotEmpty)
          AnimatorToggleRow(
            label: 'with every bone under each',
            value: l.mask.recursive,
            onChanged: (on) => s.updateLayer(
              i,
              l.copyWith(mask: l.mask.copyWith(recursive: on)),
            ),
          ),
      ],
      if (l.blending == AnimatorLayerBlending.override)
        AnimatorToggleRow(
          label: "turned in the model's space (3-D)",
          tooltip:
              'What the layer moves keeps the way its clip faces it in the '
              'model, however the bones under it turn: an aim that stays on '
              'target over a run that sways.',
          value: l.mask.meshSpace,
          onChanged: (on) => s.updateLayer(
            i,
            l.copyWith(mask: l.mask.copyWith(meshSpace: on)),
          ),
        ),
    ],
  );
}

/// The clips the graph's source offers: drag one onto the canvas for a
/// state that plays it.
@internal
class AnimatorClipsPanel extends StatelessWidget {
  const AnimatorClipsPanel({super.key, required this.session});

  /// What is edited.
  final AnimatorGraphSession session;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final clips = s.clips.value;
    if (clips.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(10),
        child: Text(
          'No clips yet. Name the atlas (hero.json) or the 3-D model '
          '(hero.glb) they come from in "Clips from", at the top.',
          style: animatorLabelStyle,
        ),
      );
    }
    final played = {
      for (final l in s.graph.value.allLayers) ...l.machine.clips,
    };
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        Text(
          'Drag a clip onto the graph for a state that plays it.',
          style: animatorLabelStyle,
        ),
        const SizedBox(height: 6),
        for (final clip in clips)
          Draggable<AnimatorClipDrag>(
            data: AnimatorClipDrag(clip),
            feedback: Material(
              color: Colors.transparent,
              child: _ClipChip(clip: clip, played: false, dragging: true),
            ),
            child: _ClipChip(clip: clip, played: played.contains(clip)),
          ),
        const SizedBox(height: 6),
        TextButton.icon(
          onPressed: () {
            final n = s.addStatesForClips(clips);
            s.say(
              n == 0 ? 'Every clip has a state already.' : 'Added $n states.',
            );
          },
          icon: const Icon(Icons.auto_awesome_motion_outlined, size: 16),
          label: const Text('A state for every clip'),
        ),
      ],
    );
  }
}

class _ClipChip extends StatelessWidget {
  const _ClipChip({
    required this.clip,
    required this.played,
    this.dragging = false,
  });

  final String clip;
  final bool played;
  final bool dragging;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 4),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      color: dragging ? EditorTheme.selectionBg : EditorTheme.panelRaised,
      borderRadius: BorderRadius.circular(5),
      border: Border.all(color: EditorTheme.border),
    ),
    child: Row(
      mainAxisSize: dragging ? MainAxisSize.min : MainAxisSize.max,
      children: [
        Icon(Icons.movie_outlined, size: 13, color: EditorTheme.textSecondary),
        const SizedBox(width: 6),
        Text(clip, style: animatorBodyStyle),
        if (played) ...[
          const SizedBox(width: 6),
          Icon(Icons.check, size: 12, color: EditorTheme.success),
        ],
      ],
    ),
  );
}
