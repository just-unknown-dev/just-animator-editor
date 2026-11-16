// An override set being edited: its graph and source read, clips swapped
// and back, undone and redone, the graph it makes for the preview, saved
// and opened again — and the window on it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_game_engine/just_game_engine.dart';

const _graph = AnimatorGraph(
  atlasPath: 'hero.json',
  entry: 'idle',
  states: [
    AnimatorState(name: 'idle', clip: 'idle'),
    AnimatorState(name: 'run', clip: 'run'),
  ],
);

void main() {
  late Directory dir;
  late String root;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('animator_override');
    root = dir.path.replaceAll('\\', '/');
    File('$root/g.animator.json').writeAsStringSync(_graph.encode());
    File('$root/goblin.json').writeAsStringSync(
      jsonEncode({
        'frames': {
          for (var i = 0; i < 4; i++)
            'f$i.png': {
              'frame': {'x': i, 'y': 0, 'w': 1, 'h': 1},
              'duration': 100,
            },
        },
        'meta': {
          'app': 'just_sprite_editor (aseprite-compatible)',
          'frameTags': [
            {'name': 'Goblin_Idle', 'from': 0, 'to': 1},
            {'name': 'Goblin_Run', 'from': 2, 'to': 3},
          ],
        },
      }),
    );
  });
  tearDown(() async {
    // A clip read may still hold a file a moment (Windows won't delete it).
    for (var i = 0; ; i++) {
      try {
        dir.deleteSync(recursive: true);
        return;
      } on FileSystemException {
        // A widget test's reads finish on its own clock: leave the folder
        // to the system's cleaning of its temp.
        if (i == 20) return;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  test('reads its graph and source; swaps clips, with undo; saves', () async {
    final s = AnimatorOverrideSetSession(
      const AnimatorOverrideSet(
        graphPath: 'g.animator.json',
        atlasPath: 'goblin.json',
      ),
      root: root,
    );
    addTearDown(s.dispose);
    await s.refresh();
    expect(s.graphClips, ['idle', 'run']);
    expect(s.sourceClips.value, ['Goblin_Idle', 'Goblin_Run']);
    expect(s.isDirty, isFalse);

    s.setClip('run', 'Goblin_Run');
    expect(s.isDirty, isTrue);
    expect(s.applied!.stateNamed('run')!.clip, 'Goblin_Run');
    expect(s.applied!.atlasPath, 'goblin.json', reason: 'plays its source');
    s.setClip('run', '');
    expect(s.set.value.clips, isEmpty, reason: 'back to the graph\'s own');
    s.undo();
    expect(s.set.value.clips, {'run': 'Goblin_Run'});
    s.redo();
    expect(s.set.value.clips, isEmpty);
    s.undo();

    final path = await s.save(to: 'goblin.animoverride.json');
    expect(s.isDirty, isFalse);
    final again = await AnimatorOverrideSetSession.open(path, root: root);
    addTearDown(again.dispose);
    await again.refresh();
    expect(again.set.value.clips, {'run': 'Goblin_Run'});
    expect(again.set.value.graphPath, 'g.animator.json');

    s.setSource('models/goblin.glb');
    await s.refresh();
    expect(s.set.value.modelPath, 'models/goblin.glb');
    expect(s.set.value.atlasPath, isEmpty);
  });

  testWidgets('the window lists the graph\'s clips, matches by name, and '
      'its preview plays the set\'s clips', (tester) async {
    tester.view
      ..physicalSize = const Size(1500, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey<AnimatorOverrideSetEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatorOverrideSetEditor(
            key: key,
            root: root,
            graphPath: 'g.animator.json',
          ),
        ),
      ),
    );
    await tester.pump();
    final editor = key.currentState!;
    final s = editor.session!;
    await tester.runAsync(() async {
      s.setSource('goblin.json');
      await s.refresh();
    });
    await tester.pump();
    expect(find.text('idle'), findsWidgets);
    expect(find.text('run'), findsWidgets);
    editor.matchByName();
    await tester.pump();
    expect(s.set.value.clips, {'idle': 'Goblin_Idle', 'run': 'Goblin_Run'});
    expect(editor.preview!.graph.value.stateNamed('idle')!.clip, 'Goblin_Idle');
    expect(find.text('SIMULATE'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    // Let the preview's clip read finish before the folder goes.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
  });
}
