// An action being edited: sections added under names of their own, a
// rename carried to what goes on to it, a removal let go of; undo; the
// action's length from its source; saved and opened again — and its
// window, whose preview plays the action's clip.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_game_engine/just_game_engine.dart';

void main() {
  late Directory dir;
  late String root;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('animator_action');
    root = dir.path.replaceAll('\\', '/');
    File('$root/hero.json').writeAsStringSync(
      jsonEncode({
        'frames': {
          for (var i = 0; i < 4; i++)
            'f$i.png': {
              'frame': {'x': i, 'y': 0, 'w': 1, 'h': 1},
              'duration': 250,
            },
        },
        'meta': {
          'app': 'just_sprite_editor (aseprite-compatible)',
          'frameTags': [
            {'name': 'slash', 'from': 0, 'to': 3},
          ],
        },
      }),
    );
  });
  tearDown(() async {
    // A clip read may still hold a file a moment (Windows won't delete it);
    // a widget test's reads finish on its own clock.
    for (var i = 0; ; i++) {
      try {
        dir.deleteSync(recursive: true);
        return;
      } on FileSystemException {
        if (i == 20) return;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  test('sections, undo, length, save and open', () async {
    final s = AnimatorActionSession(
      const AnimatorAction(clip: 'slash', atlasPath: 'hero.json', speed: 2),
      root: root,
    );
    addTearDown(s.dispose);
    await s.refreshClips();
    expect(s.sourceClips.value, ['slash']);
    expect(s.seconds, 0.5, reason: 'a second of clip at twice the speed');

    s
      ..addSection()
      ..updateSection(0, s.action.value.sections[0].copyWith(to: 0.5))
      ..addSection();
    final sections = s.action.value.sections;
    expect(sections.map((x) => (x.name, x.from)), [
      ('section', 0.0),
      ('section_2', 0.5),
    ]);
    s.updateSection(0, sections[0].copyWith(next: 'section_2'));
    s.updateSection(1, s.action.value.sections[1].copyWith(name: 'finish'));
    expect(s.action.value.sections[0].next, 'finish', reason: 'carried');
    s.updateSection(1, null);
    expect(s.action.value.sections.single.next, isEmpty, reason: 'let go');
    s.undo();
    expect(s.action.value.sections, hasLength(2));
    s.redo();
    expect(s.action.value.sections, hasLength(1));

    final path = await s.save(to: 'slash.animaction.json');
    expect(s.isDirty, isFalse);
    final again = await AnimatorActionSession.open(path, root: root);
    addTearDown(again.dispose);
    await again.refreshClips();
    expect(again.action.value.encode(), s.action.value.encode());
  });

  testWidgets('the window says what is missing, and previews the clip', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1500, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey<AnimatorActionEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatorActionEditor(key: key, root: root),
        ),
      ),
    );
    await tester.pump();
    final editor = key.currentState!;
    final s = editor.session!;
    expect(find.text('The action plays no clip.'), findsOneWidget);
    expect(find.text('SECTIONS — for combos and holds'), findsOneWidget);
    s.apply(s.action.value.copyWith(clip: 'slash', name: 'attack'));
    await tester.pump();
    expect(find.text('The action plays no clip.'), findsNothing);
    expect(
      editor.preview!.graph.value.states.single.clip,
      'slash',
      reason: 'the preview plays its clip',
    );
    expect(editor.preview!.graph.value.entry, 'attack');
    await tester.tap(find.byTooltip(RegExp('^Add a section')));
    await tester.pump();
    expect(s.action.value.sections.single.name, 'section');
    expect(find.text('SIMULATE'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
  });
}
