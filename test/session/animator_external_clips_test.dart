// A graph on a 3-D model offers the project's other models' clips too
// (`<model>#<clip>`), with their lengths; a graph on an atlas offers none;
// a graph on a 2-D skeleton offers the skeleton's own clips.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_graphics_engine/testing.dart';

void main() {
  late Directory dir;
  late String root;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('animator_external');
    root = dir.path.replaceAll('\\', '/');
    for (final name in ['hero', 'mannequin']) {
      final f = File('$root/assets/models/$name.glb');
      await f.create(recursive: true);
      await f.writeAsBytes(mannequinGlb());
    }
  });
  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Still held open on Windows: the system cleans temp up.
    }
  });

  test('a graph on a model lists the other models\' clips', () async {
    final s = AnimatorGraphSession(
      const AnimatorGraph(atlasPath: 'assets/models/hero.glb'),
      root: root,
    );
    addTearDown(s.dispose);
    await s.refreshClips();
    expect(s.clips.value, ['walk', 'idle']);
    expect(s.externalClips.value, [
      'assets/models/mannequin.glb#walk',
      'assets/models/mannequin.glb#idle',
    ]);
    // Their lengths too (the fixture's key times carry no bounds: 0).
    expect(s.clipLengths.value, contains('assets/models/mannequin.glb#walk'));
  });

  test("the project's bone mask files are found", () async {
    final mask = File('$root/assets/masks/upper.bonemask.json');
    await mask.create(recursive: true);
    await mask.writeAsString('{"version": 1, "entries": []}');
    final s = AnimatorGraphSession(const AnimatorGraph(), root: root);
    addTearDown(s.dispose);
    await s.refreshMaskFiles();
    expect(s.maskFiles.value, ['assets/masks/upper.bonemask.json']);
  });

  test('a graph on an atlas lists none', () async {
    final s = AnimatorGraphSession(
      const AnimatorGraph(atlasPath: 'hero.json'),
      root: root,
    );
    addTearDown(s.dispose);
    await s.refreshClips();
    expect(s.externalClips.value, isEmpty);
  });

  test("a graph on a 2-D skeleton offers the skeleton's clips", () async {
    const path = 'assets/skeletons/goblin.skeleton2d.json';
    final f = File('$root/$path');
    await f.create(recursive: true);
    await f.writeAsString(
      const Skeleton2DFile(
        bones: [Bone2D(name: 'root')],
        clips: {
          'idle': Clip2D(name: 'idle', duration: 2),
          'walk': Clip2D(name: 'walk', duration: 0.8),
        },
      ).encode(),
    );
    final s = AnimatorGraphSession(
      const AnimatorGraph(atlasPath: path),
      root: root,
    );
    addTearDown(s.dispose);
    await s.refreshClips();
    expect(s.clips.value, ['idle', 'walk']);
    expect(s.clipLengths.value, {'idle': 2.0, 'walk': 0.8});
    expect(s.externalClips.value, isEmpty);
  });
}
