// The animator graph session: what editing does to the graph, and
// where its clip names come from.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_game_engine/just_game_engine.dart';

List<int> _u32(int v) => [
  v & 255,
  (v >> 8) & 255,
  (v >> 16) & 255,
  (v >> 24) & 255,
];

/// [n] one-pixel frames, as an exported atlas lists them: a tag is a clip
/// to the engine only over frames the atlas has.
Map<String, dynamic> _frames(int n) => {
  for (var i = 0; i < n; i++)
    'f$i.png': {
      'frame': {'x': i, 'y': 0, 'w': 1, 'h': 1},
      'duration': 100,
    },
};

void main() {
  group('editing', () {
    late AnimatorGraphSession s;
    setUp(() => s = AnimatorGraphSession(const AnimatorGraph(), root: '.'));
    tearDown(() => s.dispose());

    test('the first state is the entry; names stay unique', () {
      expect(s.addState(0, 0, clip: 'idle'), 'idle');
      expect(s.addState(0, 0, clip: 'idle'), 'idle2');
      expect(s.graph.value.entry, 'idle');
      expect(
        s.graph.value.stateNamed('idle')!.clip,
        isEmpty,
        reason: 'named for it',
      );
      expect(s.graph.value.stateNamed('idle2')!.clip, 'idle');
      expect(s.selection.value, const AnimatorGraphSelection.state('idle2'));
      expect(s.isDirty, isTrue);
    });

    test('blend trees: added on a number parameter, following its rename', () {
      s.addState(0, 0, clip: 'walk');
      s.addBlendTree(s.graph.value.stateNamed('walk')!);
      expect(s.graph.value.stateNamed('walk')!.blend, isNull);
      expect(s.message.value, contains('number parameter'));
      s.addParameter(name: 'speed', type: AnimatorParameterType.float);
      s.addBlendTree(s.graph.value.stateNamed('walk')!);
      final tree = s.graph.value.stateNamed('walk')!.blend!;
      expect((tree.parameter, tree.motions.single.clip), ('speed', 'walk'));
      s.updateParameter(
        'speed',
        s.graph.value.parameterNamed('speed')!.copyWith(name: 'pace'),
      );
      expect(s.graph.value.stateNamed('walk')!.blend!.parameter, 'pace');
      // A crossfade, and both read back from the saved file as version 2.
      s
        ..addState(0, 0, clip: 'idle')
        ..addTransition('idle', 'walk');
      s.updateTransition(
        0,
        s.graph.value.transitions.first.copyWith(duration: 0.2),
      );
      final back = AnimatorGraph.parse(s.graph.value.encode());
      expect(jsonDecode(s.graph.value.encode())['version'], 2);
      expect(back.transitions.first.duration, 0.2);
      expect(back.stateNamed('walk')!.blend!.parameter, 'pace');
    });

    test('renaming a state follows through transitions and the entry', () {
      s
        ..addState(0, 0, clip: 'idle')
        ..addState(0, 0, clip: 'run')
        ..addTransition('idle', 'run')
        ..addTransition(AnimatorTransition.anyState, 'idle');
      s.updateState(
        'idle',
        s.graph.value.stateNamed('idle')!.copyWith(name: 'stand'),
      );
      expect(s.graph.value.entry, 'stand');
      expect(
        [for (final t in s.graph.value.transitions) '${t.from}>${t.to}'],
        ['stand>run', '*>stand'],
      );
      // A name already taken is refused.
      s.updateState(
        'stand',
        s.graph.value.stateNamed('stand')!.copyWith(name: 'run'),
      );
      expect(s.graph.value.stateNamed('stand'), isNotNull);
      expect(s.message.value, contains('name of its own'));
    });

    test('a new transition waits for the clip; a repeat selects the old one; '
        'a state may lead to itself, to start again', () {
      s
        ..addState(0, 0, clip: 'a')
        ..addState(0, 0, clip: 'b')
        ..addTransition('a', 'b');
      expect(s.graph.value.transitions.single.hasExitTime, isTrue);
      expect(s.graph.value.validate(), isEmpty);
      s.addTransition('a', 'b');
      expect(s.graph.value.transitions, hasLength(1));
      expect(
        s.selection.value,
        const AnimatorGraphSelection.transition('a', 'b'),
      );
      s.addTransition('a', 'a');
      final loop = s.graph.value.transitions.last;
      expect((loop.from, loop.to), ('a', 'a'));
    });

    test('removing a state or a parameter removes what hung on it', () {
      s
        ..addState(0, 0, clip: 'a')
        ..addState(0, 0, clip: 'b')
        ..addTransition('a', 'b')
        ..addParameter(name: 'speed', binding: 'speedX');
      final p = s.graph.value.parameters.single;
      s.updateTransition(
        0,
        s.graph.value.transitions.single.copyWith(
          conditions: [s.defaultConditionFor(p)],
        ),
      );
      expect(
        s.graph.value.transitions.single.conditions.single.op,
        AnimatorOp.greater,
      );

      s.updateParameter('speed', p.copyWith(name: 'velocity'));
      expect(
        s.graph.value.transitions.single.conditions.single.parameter,
        'velocity',
      );
      s.removeParameter('velocity');
      expect(s.graph.value.transitions.single.conditions, isEmpty);
      s.removeState('b');
      expect(s.graph.value.transitions, isEmpty);
    });

    test('dragging a node is one undo step', () {
      s.addState(10, 10, clip: 'a');
      for (var i = 1; i <= 5; i++) {
        s.moveState('a', 10.0 + i * 10, 10, commit: false);
      }
      s.moveState('a', 60, 10, commit: true);
      expect(s.graph.value.stateNamed('a')!.x, 60);
      s.undo();
      expect(s.graph.value.stateNamed('a')!.x, 10);
      s.undo();
      expect(s.graph.value.states, isEmpty);
      s
        ..redo()
        ..redo();
      expect(s.graph.value.stateNamed('a')!.x, 60);
    });

    test(
      'states for every clip in the atlas, and a save the engine reads',
      () async {
        final dir = Directory.systemTemp.createTempSync('animator_graph');
        addTearDown(() => dir.deleteSync(recursive: true));
        final root = dir.path.replaceAll('\\', '/');
        File('$root/hero.json').writeAsStringSync(
          jsonEncode({
            'frames': _frames(6),
            'meta': {
              // What the studio's export writes, and what makes the engine
              // read the clips from the tags.
              'app': 'just_sprite_editor (aseprite-compatible)',
              'frameTags': [
                {'name': 'idle', 'from': 0, 'to': 1},
                {'name': 'run', 'from': 2, 'to': 5},
              ],
            },
          }),
        );
        final session = AnimatorGraphSession(
          const AnimatorGraph(atlasPath: 'hero.json'),
          root: root,
        );
        addTearDown(session.dispose);
        expect(await session.readClipNames(), ['idle', 'run']);
        expect(session.addStatesForClips(await session.readClipNames()), 2);
        expect(session.addStatesForClips(await session.readClipNames()), 0);
        expect(session.graph.value.entry, 'idle');

        await session.save(to: 'hero.animator.json');
        expect(session.isDirty, isFalse);
        final reopened = await AnimatorGraphSession.open(
          'hero.animator.json',
          root: root,
        );
        addTearDown(reopened.dispose);
        expect(reopened.graph.value.toJson(), session.graph.value.toJson());
      },
    );

    test(
      "a 3-D model's animations are its clips, in a .gltf or a .glb",
      () async {
        final dir = Directory.systemTemp.createTempSync('animator_model');
        addTearDown(() => dir.deleteSync(recursive: true));
        final root = dir.path.replaceAll('\\', '/');
        Map<String, Object> moving(String path) => {
          'channels': [
            {
              'sampler': 0,
              'target': {'node': 0, 'path': path},
            },
          ],
          'samplers': [],
        };
        // As a game loads it: a clip of each animation that moves a node,
        // named by its name or else its place — so none of `blink`, which
        // moves only morph weights. A clip named "" no state can play.
        final json = jsonEncode({
          'asset': {'version': '2.0'},
          'nodes': [{}],
          'animations': [
            {'name': 'walk', ...moving('translation')},
            moving('rotation'),
            {'name': 'blink', ...moving('weights')},
            {'name': '', ...moving('scale')},
          ],
        });
        File('$root/hero.gltf').writeAsStringSync(json);
        // A .glb: header, then the JSON chunk padded to 4 bytes.
        final text = utf8.encode(json.padRight((json.length + 3) & ~3));
        final glb = BytesBuilder()
          ..add(utf8.encode('glTF'))
          ..add(_u32(2))
          ..add(_u32(20 + text.length))
          ..add(_u32(text.length))
          ..add(utf8.encode('JSON'))
          ..add(text);
        File('$root/hero.glb').writeAsBytesSync(glb.toBytes());
        for (final file in ['hero.gltf', 'hero.glb']) {
          final session = AnimatorGraphSession(
            AnimatorGraph(atlasPath: file),
            root: root,
          );
          addTearDown(session.dispose);
          expect(await session.readClipNames(), [
            'walk',
            'animation 1',
          ], reason: file);
        }
      },
    );
  });

  group('in a project folder', () {
    late String root;
    setUp(() {
      final dir = Directory.systemTemp.createTempSync('animator_guards');
      root = dir.path.replaceAll(r'\', '/');
      addTearDown(() => dir.deleteSync(recursive: true));
    });

    AnimatorGraphSession session([
      AnimatorGraph graph = const AnimatorGraph(),
    ]) {
      final s = AnimatorGraphSession(graph, root: root);
      addTearDown(s.dispose);
      return s;
    }

    test('a state for every clip keeps every state name its own', () {
      final s = session()..addState(0, 0, clip: 'run_cycle');
      s.updateState(
        'run_cycle',
        s.graph.value
            .stateNamed('run_cycle')!
            .copyWith(name: 'run', clip: 'run_cycle'),
      );
      expect(s.addStatesForClips(['run', 'run_cycle', 'idle']), 2);
      expect(
        [for (final st in s.graph.value.states) st.name],
        ['run', 'run2', 'idle'],
      );
      expect(s.graph.value.stateNamed('run2')!.clipName, 'run');
      expect(s.graph.value.validate(), isEmpty);
    });

    test('a removed parameter is let go of by the blend trees too', () {
      final s = session()
        ..addParameter(name: 'speed')
        ..addState(0, 0, clip: 'walk');
      s.addBlendTree(s.graph.value.stateNamed('walk')!);
      expect(s.graph.value.stateNamed('walk')!.blend!.parameter, 'speed');
      s.removeParameter('speed');
      final tree = s.graph.value.stateNamed('walk')!.blend!;
      expect(tree.parameter, isEmpty);
      expect(tree.motions, hasLength(1), reason: 'the motions are kept');
    });

    test('a drag the pointer lost is one step, where the node got to', () {
      final s = session()..addState(10, 10, clip: 'a');
      s
        ..moveState('a', 30, 10, commit: false)
        ..moveState('a', 50, 10, commit: false)
        ..endMove('a');
      expect(s.graph.value.stateNamed('a')!.x, 50);
      s.undo();
      expect(s.graph.value.stateNamed('a')!.x, 10);
      // With no drag going on, there is nothing to end.
      s.endMove('a');
      expect(s.canRedo, isTrue);
    });

    group('clips', () {
      // An atlas as the studio exports it: its `meta.app` says Aseprite,
      // which is what makes the engine take the tags as clips.
      void atlas(String file, List<String> clips) =>
          File('$root/$file').writeAsStringSync(
            jsonEncode({
              'frames': _frames(clips.length),
              'meta': {
                'app': 'just_sprite_editor (aseprite-compatible)',
                'frameTags': [
                  for (var i = 0; i < clips.length; i++)
                    {'name': clips[i], 'from': i, 'to': i},
                ],
              },
            }),
          );

      // No clock in it: what is read again is decided by the file, not by
      // how long ago it was read.
      test('are read again when their source changes, and only then', () async {
        atlas('hero.json', ['idle']);
        final s = session(const AnimatorGraph(atlasPath: 'hero.json'));
        expect(s.clips.value, isEmpty, reason: 'not read until asked');
        await s.refreshClips();
        expect(s.clips.value, ['idle']);
        final first = s.clips.value;
        await s.refreshClips();
        expect(s.clips.value, same(first), reason: 'nothing changed');
        atlas('hero.json', ['idle', 'run']);
        await s.refreshClips();
        expect(s.clips.value, ['idle', 'run'], reason: 'the file changed');
        expect(await s.readClipNames(), ['idle', 'run']);

        atlas('other.json', ['jump']);
        s.apply(s.graph.value.copyWith(atlasPath: 'other.json'));
        await s.refreshClips();
        expect(s.clips.value, ['jump'], reason: 'another source');
      });

      test('are the clips the game has: the engine reads the atlas', () async {
        // No `meta.app` naming Aseprite: the engine reads this one as
        // TexturePacker's, which takes no clips from tags — and so a game
        // playing it has no "idle". Offering one was a clip the game
        // lacked.
        File('$root/plain.json').writeAsStringSync(
          jsonEncode({
            'frames': <String, dynamic>{},
            'meta': {
              'frameTags': [
                {'name': 'idle', 'from': 0, 'to': 0},
              ],
            },
            'clips': {
              'run': {
                'frames': [0],
              },
            },
          }),
        );
        expect(
          await session(
            const AnimatorGraph(atlasPath: 'plain.json'),
          ).readClipNames(),
          isEmpty,
        );
        // A grid sheet's clips are under `clips`, as the engine reads them.
        File('$root/grid.json').writeAsStringSync(
          jsonEncode({
            'meta': {
              'image': 'grid.png',
              'frameWidth': 16,
              'frameHeight': 16,
              'columns': 4,
              'rows': 1,
            },
            'clips': {
              'run': {
                'frames': [0, 1, 2],
              },
            },
          }),
        );
        expect(
          await session(
            const AnimatorGraph(atlasPath: 'grid.json'),
          ).readClipNames(),
          ['run'],
        );
      });

      test("of a .glb come from its JSON, not the rest of it", () async {
        final json = jsonEncode({
          'nodes': [{}],
          'animations': [
            {
              'name': 'wave',
              'channels': [
                {
                  'sampler': 0,
                  'target': {'node': 0, 'path': 'rotation'},
                },
              ],
            },
          ],
        });
        final text = utf8.encode(json.padRight((json.length + 3) & ~3));
        // A JSON chunk, then a "binary" one that is not even complete.
        final glb = BytesBuilder()
          ..add(utf8.encode('glTF'))
          ..add(_u32(2))
          ..add(_u32(20 + text.length + (1 << 20)))
          ..add(_u32(text.length))
          ..add(utf8.encode('JSON'))
          ..add(text)
          ..add(Uint8List(64 * 1024));
        File('$root/hero.glb').writeAsBytesSync(glb.toBytes());
        final s = session(const AnimatorGraph(atlasPath: 'hero.glb'));
        expect(await s.readClipNames(), ['wave']);
      });
    });

    test(
      'a saved graph is written whole, with nothing left beside it',
      () async {
        final s = session()..addState(0, 0, clip: 'idle');
        await s.save(to: 'g.animator.json');
        await s.save(to: 'g.animator.json');
        expect(
          Directory(
            root,
          ).listSync().map((e) => e.path.split(RegExp(r'[\\/]')).last),
          ['g.animator.json'],
        );
        expect(
          AnimatorGraph.parse(
            File('$root/g.animator.json').readAsStringSync(),
          ).entry,
          'idle',
        );
      },
    );
  });
}
