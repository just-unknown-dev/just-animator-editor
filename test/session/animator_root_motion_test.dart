// Root motion in the Animator: a 1-D blend's thresholds laid out by how
// fast each clip moves the model's root, and the Layers tab turning root
// motion on, from a bone, along the ground or every way.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_graphics_engine/testing.dart';

/// A bar whose `root` walks from z 0 to 2 over 1 s (`walk`) under an
/// armature at half scale — 1 m/s in the model; `idle` moves nothing.
Uint8List _walkerGlb() {
  final w = GlbWriter();
  final mesh = w.addMesh([
    {
      'attributes': {
        'POSITION': w.addFloats(
          [0, 0, 0, 0.1, 0, 0, 0, 1, 0],
          'VEC3',
          withBounds: true,
        ),
        'JOINTS_0': w.addInts(
          [0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0],
          'VEC4',
          5121,
        ),
        'WEIGHTS_0': w.addFloats([1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0], 'VEC4'),
      },
      'indices': w.addInts([0, 1, 2], 'SCALAR', 5123, indices: true),
    },
  ], name: 'Walker');
  final tip = w.addNode({
    'name': 'tip',
    'translation': [0, 1, 0],
  });
  final root = w.addNode({
    'name': 'root',
    'children': [tip],
  });
  final armature = w.addNode({
    'name': 'Armature',
    'scale': [0.5, 0.5, 0.5],
    'children': [root],
  });
  w.addSkin({
    'joints': [root, tip],
    'inverseBindMatrices': w.addFloats([
      1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, //
      1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, -1, 0, 1,
    ], 'MAT4'),
  });
  w.setScene([
    w.addNode({'name': 'Walker', 'mesh': mesh, 'skin': 0}),
    armature,
  ]);
  final times = w.addFloats([0, 1], 'SCALAR');
  w
    ..addAnimation({
      'name': 'walk',
      'samplers': [
        {
          'input': times,
          'output': w.addFloats([0, 0, 0, 0, 0, 2], 'VEC3'),
          'interpolation': 'LINEAR',
        },
      ],
      'channels': [
        {
          'sampler': 0,
          'target': {'node': root, 'path': 'translation'},
        },
      ],
    })
    ..addAnimation({
      'name': 'idle',
      'samplers': [
        {
          'input': times,
          'output': w.addFloats([0, 0, 0, 1, 0, 0, 0, 1], 'VEC4'),
          'interpolation': 'LINEAR',
        },
      ],
      'channels': [
        {
          'sampler': 0,
          'target': {'node': tip, 'path': 'rotation'},
        },
      ],
    });
  return w.toGlb();
}

void main() {
  test("thresholds from root speed: each clip at its root's speed, times "
      "the motion's; one that does not travel is left", () async {
    final dir = Directory.systemTemp.createTempSync('animator_root');
    addTearDown(() => dir.deleteSync(recursive: true));
    final root = dir.path.replaceAll('\\', '/');
    File('$root/walker.glb').writeAsBytesSync(_walkerGlb());
    final s = AnimatorGraphSession(
      const AnimatorGraph(
        atlasPath: 'walker.glb',
        parameters: [AnimatorParameter(name: 'speed')],
        entry: 'Move',
        states: [
          AnimatorState(
            name: 'Move',
            blend: AnimatorBlendTree(
              parameter: 'speed',
              motions: [
                AnimatorBlendMotion(clip: 'idle', threshold: 0.3),
                AnimatorBlendMotion(clip: 'walk', threshold: 9),
                AnimatorBlendMotion(clip: 'walk', threshold: 9, speed: 2),
              ],
            ),
          ),
        ],
      ),
      root: root,
    );
    addTearDown(s.dispose);
    expect(await s.thresholdsFromRootSpeed('Move'), 2);
    final motions = s.graph.value.stateNamed('Move')!.blend!.motions;
    expect([for (final m in motions) m.threshold], [0.3, 1, 2]);
    expect(s.canUndo, isTrue, reason: 'one step to undo');
    expect(await s.thresholdsFromRootSpeed('nope'), 0);
  });

  testWidgets('the Layers tab turns root motion on, from a bone', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1500, 1200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey<AnimatorGraphEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatorGraphEditor(key: key, root: '.'),
        ),
      ),
    );
    await tester.pump();
    final s = key.currentState!.session!;
    await tester.tap(find.text('Layers'));
    await tester.pump();
    expect(find.text('ROOT MOTION — 3-D'), findsOneWidget);
    await tester.tap(find.text('The clips move the character'));
    await tester.pump();
    expect(s.graph.value.rootMotion, isNotNull);
    expect(s.graph.value.neededVersion, 3);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('root-bone-')),
        matching: find.byType(EditableText),
      ),
      'hips',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(s.graph.value.rootMotion!.bone, 'hips');
    await tester.tap(find.text('The clips move the character'));
    await tester.pump();
    expect(s.graph.value.rootMotion, isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
