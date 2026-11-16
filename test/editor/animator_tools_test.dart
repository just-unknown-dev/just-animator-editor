// The clip lengths the session reads with the names, and the inspector's
// tools: a transition laid out in time and a blend tree's space, each
// changed by a drag, as one step when let go.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_animator_editor/src/editor/animator_blend_space.dart';
import 'package:just_animator_editor/src/editor/animator_transition_timeline.dart';
import 'package:just_game_engine/just_game_engine.dart';

void main() {
  group('clip lengths', () {
    late String root;
    setUp(() {
      final dir = Directory.systemTemp.createTempSync('animator_lengths');
      root = dir.path.replaceAll('\\', '/');
      addTearDown(() => dir.deleteSync(recursive: true));
    });

    test("an atlas's clip is its frames added up", () async {
      File('$root/hero.json').writeAsStringSync(
        jsonEncode({
          'frames': {
            for (var i = 0; i < 4; i++)
              'f$i': {
                'frame': {'x': i * 4, 'y': 0, 'w': 4, 'h': 4},
                'duration': 100,
              },
          },
          'meta': {
            'app': 'aseprite',
            'frameTags': [
              {'name': 'idle', 'from': 0, 'to': 0},
              {'name': 'run', 'from': 1, 'to': 3},
            ],
          },
        }),
      );
      final s = AnimatorGraphSession(
        const AnimatorGraph(atlasPath: 'hero.json'),
        root: root,
      );
      addTearDown(s.dispose);
      await s.refreshClips();
      expect(s.clips.value, ['idle', 'run']);
      expect(s.clipLengths.value['idle'], closeTo(0.1, 1e-9));
      expect(s.clipLengths.value['run'], closeTo(0.3, 1e-9));
    });

    test("a model's animation lasts to its last key", () async {
      File('$root/hero.gltf').writeAsStringSync(
        jsonEncode({
          'asset': {'version': '2.0'},
          'nodes': [{}],
          'accessors': [
            {
              'max': [0.8],
              'min': [0],
              'count': 2,
              'type': 'SCALAR',
            },
            {
              'max': [1.5],
              'min': [0],
              'count': 2,
              'type': 'SCALAR',
            },
          ],
          'animations': [
            {
              'name': 'walk',
              'channels': [
                {
                  'sampler': 0,
                  'target': {'node': 0, 'path': 'translation'},
                },
                {
                  'sampler': 1,
                  'target': {'node': 0, 'path': 'rotation'},
                },
              ],
              'samplers': [
                {'input': 0, 'output': 0},
                {'input': 1, 'output': 1},
              ],
            },
          ],
        }),
      );
      final s = AnimatorGraphSession(
        const AnimatorGraph(atlasPath: 'hero.gltf'),
        root: root,
      );
      addTearDown(s.dispose);
      await s.refreshClips();
      expect(s.clipLengths.value['walk'], 1.5);
    });
  });

  Future<void> host(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(child: SizedBox(width: 400, child: child)),
      ),
    ),
  );

  testWidgets('the transition timeline: the exit marker and the end of the '
      'blend are dragged, and kept when let go', (tester) async {
    final changes = <AnimatorTransition>[];
    await host(
      tester,
      AnimatorTransitionTimeline(
        transition: const AnimatorTransition(
          from: 'a',
          to: 'b',
          hasExitTime: true,
          exitTime: 0.5,
          duration: 0.25,
        ),
        fromName: 'a',
        toName: 'b',
        fromLength: 1,
        toLength: 1,
        onChanged: changes.add,
      ),
    );
    final box = tester.getRect(find.byType(CustomPaint).last);
    // The span shown: max(1 × 1.1, 0.5 + max(0.25, 1) + 0.1) = 1.6 s.
    final perSecond = box.width / 1.6;
    final exitX = box.left + 0.5 * perSecond;
    await tester.dragFrom(
      Offset(exitX, box.top + 30),
      Offset(0.2 * perSecond, 0),
    );
    await tester.pump();
    expect(changes, hasLength(1));
    expect(changes.single.exitTime, closeTo(0.7, 0.03));
    expect(changes.single.duration, 0.25, reason: 'only the exit moved');
  });

  testWidgets('the blend space: dragging a motion moves its threshold; the '
      'preview point weighs the motions', (tester) async {
    final changes = <AnimatorBlendTree>[];
    final previews = <Map<String, double>>[];
    const tree = AnimatorBlendTree(
      parameter: 'speed',
      motions: [
        AnimatorBlendMotion(clip: 'walk', threshold: 0),
        AnimatorBlendMotion(clip: 'run', threshold: 2),
      ],
    );
    await host(
      tester,
      AnimatorBlendSpace(
        tree: tree,
        onChanged: changes.add,
        onPreview: previews.add,
      ),
    );
    final box = tester.getRect(find.byType(CustomPaint).last);
    // Shown: -0.3 to 2.3 (a 15% margin round 0–2).
    double xOf(double unit) => box.left + (unit + 0.3) / 2.6 * box.width;
    // The preview point, from nothing at a motion: a drag on empty space.
    await tester.dragFrom(Offset(xOf(1), box.center.dy), const Offset(1, 0));
    await tester.pump();
    expect(previews.last['speed'], closeTo(1, 0.05));
    expect(changes, isEmpty, reason: 'previewing changes nothing');

    await tester.dragFrom(
      Offset(xOf(2), box.center.dy),
      Offset(xOf(1.5) - xOf(2), 0),
    );
    await tester.pump();
    expect(changes.single.motions[1].threshold, closeTo(1.5, 0.05));
    expect(changes.single.motions[0].threshold, 0);
  });
}
