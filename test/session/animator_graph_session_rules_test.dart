// The rules an edit of an animator graph keeps: a renamed state plays what
// it played, numbers a file can hold, names a state can have, the first of
// two of one name, undo during a drag, a selection across undo, defaults
// through a type change, and files only where the animator may write.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_animator_editor/src/editor/animator_fields.dart';
import 'package:just_game_engine/just_game_engine.dart';

void main() {
  late String root;
  setUp(() {
    final dir = Directory.systemTemp.createTempSync('animator_rules');
    root = dir.path.replaceAll(r'\', '/');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  AnimatorGraphSession session([AnimatorGraph graph = const AnimatorGraph()]) {
    final s = AnimatorGraphSession(graph, root: root);
    addTearDown(s.dispose);
    return s;
  }

  group('a renamed state', () {
    test('made for a clip goes on playing that clip', () {
      final s = session()..addStatesForClips(['run', 'idle']);
      final run = s.graph.value.stateNamed('run')!;
      expect(run.clip, isEmpty, reason: 'plays the clip of its own name');
      s.updateState('run', run.copyWith(name: 'Running'));
      final renamed = s.graph.value.stateNamed('Running')!;
      expect(renamed.clipName, 'run');
      // What is saved says so: the file plays "run", not "Running".
      final saved = AnimatorGraph.parse(s.graph.value.encode());
      expect(saved.stateNamed('Running')!.clipName, 'run');
    });

    test('that names its clip keeps it, and one renamed back is as it was', () {
      final s = session()..addState(0, 0, clip: 'jump');
      s.updateState(
        'jump',
        s.graph.value.stateNamed('jump')!.copyWith(clip: 'leap'),
      );
      s.updateState(
        'jump',
        s.graph.value.stateNamed('jump')!.copyWith(name: 'hop'),
      );
      expect(s.graph.value.stateNamed('hop')!.clip, 'leap');
      s.undo();
      expect(s.graph.value.stateNamed('jump')!.clip, 'leap');
    });

    test(
      'playing a clip the source lacks is a problem the header shows',
      () async {
        final s = session()..addStatesForClips(['run']);
        expect(
          s.clipProblems(),
          isEmpty,
          reason: 'nothing read: nothing known',
        );
        s.clips.value = ['run', 'idle'];
        expect(s.clipProblems(), isEmpty);
        s.updateState(
          'run',
          s.graph.value.stateNamed('run')!.copyWith(clip: 'sprint'),
        );
        expect(s.clipProblems().single, contains('"sprint"'));
      },
    );
  });

  group('numbers a file can hold', () {
    test('a typed field takes no infinity, NaN or 1e400', () {
      for (final text in ['Infinity', 'NaN', '1e400', '-Infinity', 'x']) {
        expect(isFiniteNumber(text), isFalse, reason: text);
      }
      expect(isFiniteNumber(' 2.5 '), isTrue);
      expect(isFiniteNumber('-1'), isTrue);
      expect(isFiniteNumber('-1', atLeastZero: true), isFalse);
    });

    testWidgets('a number field puts back what it had for 1e400', (
      tester,
    ) async {
      final kept = <double>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatorTextField.number(value: '1.0', onNumber: kept.add),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), '1e400');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(kept, isEmpty);
      expect(find.text('1.0'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '2');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(kept, [2.0]);
    });

    test(
      'a save of one that got in names the field, and writes nothing',
      () async {
        final s = session()..addState(0, 0, clip: 'run');
        s.updateState(
          'run',
          s.graph.value.stateNamed('run')!.copyWith(speed: double.infinity),
        );
        await expectLater(
          s.save(to: 'g.animator.json'),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('State "run": Speed is Infinity'),
            ),
          ),
        );
        expect(File('$root/g.animator.json').existsSync(), isFalse);
        // Put right, it saves.
        s.undo();
        await s.save(to: 'g.animator.json');
        expect(File('$root/g.animator.json').existsSync(), isTrue);
      },
    );

    test('every number in a graph is looked at', () {
      String? bad(AnimatorGraph g) => AnimatorGraphSession.nonFiniteField(g);
      const a = AnimatorState(name: 'a');
      expect(bad(const AnimatorGraph(states: [a])), isNull);
      expect(
        bad(
          AnimatorGraph(
            states: [
              a.copyWith(
                blend: const AnimatorBlendTree(
                  parameter: 'p',
                  motions: [
                    AnimatorBlendMotion(clip: 'c', threshold: double.nan),
                  ],
                ),
              ),
            ],
          ),
        ),
        contains('blend motion 1 threshold'),
      );
      expect(
        bad(
          const AnimatorGraph(
            states: [a],
            transitions: [
              AnimatorTransition(
                from: 'a',
                to: 'a',
                conditions: [
                  AnimatorCondition(
                    parameter: 'speed',
                    op: AnimatorOp.greater,
                    value: double.infinity,
                  ),
                ],
              ),
            ],
          ),
        ),
        contains('the condition on "speed"'),
      );
      expect(
        bad(
          const AnimatorGraph(
            parameters: [
              AnimatorParameter(
                name: 'p',
                defaultValue: double.negativeInfinity,
              ),
            ],
          ),
        ),
        contains('Parameter "p"'),
      );
    });
  });

  group('state names', () {
    test('"*" — any state, in a transition — is no name for a state', () {
      final s = session()
        ..addState(0, 0, clip: 'fall')
        ..addState(0, 0, clip: 'land')
        ..addTransition('fall', 'land');
      s.updateState(
        'fall',
        s.graph.value.stateNamed('fall')!.copyWith(name: '*'),
      );
      expect(s.graph.value.stateNamed('fall'), isNotNull);
      expect(s.graph.value.transitions.single.isFromAny, isFalse);
      expect(s.message.value, contains('any state'));
    });

    test('a clip named like a sentinel makes a state of another name', () {
      final s = session();
      expect(s.addState(0, 0, clip: '*'), 'state');
      expect(s.graph.value.stateNamed('state')!.clipName, '*');
      expect(
        s.addStatesForClips([AnimatorTransition.anyState]),
        0,
        reason: 'already played',
      );
      s.addStatesForClips([AnimatorGraphSession.entryNode]);
      expect(
        s.graph.value.states.map((st) => st.name),
        isNot(contains(AnimatorGraphSession.entryNode)),
      );
    });
  });

  group('two states of one name, in a file written by hand', () {
    AnimatorGraph twoHits() => const AnimatorGraph(
      states: [
        AnimatorState(name: 'hit', clip: 'hit_a', x: 10),
        AnimatorState(name: 'hit', clip: 'hit_b', x: 200),
      ],
      parameters: [
        AnimatorParameter(name: 'p'),
        AnimatorParameter(name: 'p', type: AnimatorParameterType.bool),
      ],
    );

    test('an edit reaches the first, and the second is kept', () {
      final s = session(twoHits());
      s.updateState('hit', s.graph.value.stateNamed('hit')!.copyWith(speed: 2));
      expect(
        [for (final st in s.graph.value.states) st.clip],
        ['hit_a', 'hit_b'],
      );
      expect([for (final st in s.graph.value.states) st.speed], [2, 1]);
      s.moveState('hit', 50, 0, commit: true);
      expect([for (final st in s.graph.value.states) st.x], [50, 200]);
      s.removeState('hit');
      expect(s.graph.value.states.single.clip, 'hit_b');
      s.updateParameter('p', const AnimatorParameter(name: 'p', binding: 'x'));
      expect(
        [for (final p in s.graph.value.parameters) p.binding],
        ['x', null],
      );
    });

    test('Rename duplicates gives each a name of its own', () {
      final s = session(twoHits());
      expect(s.renameDuplicates(), 2);
      expect([for (final st in s.graph.value.states) st.name], ['hit', 'hit2']);
      expect(s.graph.value.stateNamed('hit2')!.clipName, 'hit_b');
      expect([for (final p in s.graph.value.parameters) p.name], ['p', 'p2']);
      expect(s.graph.value.validate(), isEmpty);
      expect(s.renameDuplicates(), 0);
    });
  });

  test('undo during a drag takes back the drag, and only the drag', () {
    final s = session()..addState(10, 10, clip: 'a');
    s.addParameter(name: 'speed');
    s
      ..moveState('a', 30, 10, commit: false)
      ..moveState('a', 40, 10, commit: false);
    s.undo();
    expect(s.graph.value.stateNamed('a')!.x, 10, reason: 'where it began');
    expect(s.graph.value.parameterNamed('speed'), isNotNull);
    // The drag goes on from there, and is one step.
    s
      ..moveState('a', 70, 10, commit: false)
      ..moveState('a', 80, 10, commit: true);
    s.undo();
    expect(s.graph.value.stateNamed('a')!.x, 10);
    expect(s.graph.value.parameterNamed('speed'), isNotNull);
    s.undo();
    expect(s.graph.value.parameterNamed('speed'), isNull);
  });

  test('a selected transition stays the one picked across an undo', () {
    final s = session()
      ..addState(0, 0, clip: 'a')
      ..addState(0, 0, clip: 'b')
      ..addState(0, 0, clip: 'c')
      ..addTransition('a', 'b')
      ..addTransition('b', 'c');
    s.removeTransition(0);
    s.selection.value = AnimatorGraphSelection.of(
      s.graph.value.transitions.single,
    );
    s.undo();
    final i = s.selection.value!.transitionIn(s.graph.value)!;
    expect(s.graph.value.transitions[i].from, 'b');
    expect(i, 1);
    // An edit of it keeps it selected.
    s.updateTransition(i, s.graph.value.transitions[i].copyWith(priority: 3));
    expect(s.selection.value!.transitionIn(s.graph.value), 1);
  });

  group("a parameter's default", () {
    test('can be set, and goes back to zero / false', () {
      final s = session()
        ..addParameter(name: 'grounded', type: AnimatorParameterType.bool);
      s.setParameterDefault('grounded', true);
      expect(s.graph.value.parameterNamed('grounded')!.initialValue, isTrue);
      s.setParameterDefault('grounded', null);
      expect(s.graph.value.parameterNamed('grounded')!.defaultValue, isNull);
    });

    test('is kept through a change of type, as the new type reads it', () {
      final s = session()..addParameter(name: 'speed');
      s.setParameterDefault('speed', 2.5);
      s.changeParameterType('speed', AnimatorParameterType.int);
      expect(s.graph.value.parameterNamed('speed')!.defaultValue, 2);
      s.changeParameterType('speed', AnimatorParameterType.bool);
      expect(s.graph.value.parameterNamed('speed')!.defaultValue, isTrue);
      s.changeParameterType('speed', AnimatorParameterType.float);
      expect(s.graph.value.parameterNamed('speed')!.defaultValue, 1.0);
      expect(
        s.graph.value.parameterNamed('speed')!.binding,
        isNull,
        reason: 'the rest of it kept too',
      );
    });

    test('that is not finite is refused', () {
      final s = session()..addParameter(name: 'speed');
      s.setParameterDefault('speed', double.infinity);
      expect(s.graph.value.parameterNamed('speed')!.defaultValue, isNull);
      expect(s.message.value, contains('finite'));
    });
  });

  group('files', () {
    test('a graph with blend trees comes back from its file as it was '
        'saved, and saved again unchanged is the same file', () async {
      const graph = AnimatorGraph(
        atlasPath: 'hero.glb',
        entry: 'idle',
        parameters: [
          AnimatorParameter(name: 'speed', defaultValue: 1.5),
          AnimatorParameter(name: 'turn'),
          AnimatorParameter(
            name: 'grounded',
            type: AnimatorParameterType.bool,
            binding: 'grounded',
          ),
        ],
        states: [
          AnimatorState(name: 'idle', clip: 'breathe', timeline: 't.json'),
          AnimatorState(
            name: 'move',
            x: 10,
            y: 20,
            speed: 1.25,
            loop: false,
            blend: AnimatorBlendTree(
              type: AnimatorBlendType.twoD,
              parameter: 'speed',
              parameterY: 'turn',
              motions: [
                AnimatorBlendMotion(clip: 'walk', y: 1, speed: 1.1),
                AnimatorBlendMotion(clip: 'run', x: 1),
              ],
            ),
          ),
        ],
        transitions: [
          AnimatorTransition(
            from: 'idle',
            to: 'move',
            conditions: [
              AnimatorCondition(
                parameter: 'speed',
                op: AnimatorOp.greater,
                value: 0.1,
              ),
            ],
            duration: 0.2,
            priority: 2,
          ),
        ],
      );
      await session(graph).save(to: 'hero.animator.json');
      final file = File('$root/hero.animator.json');
      final written = file.readAsStringSync();
      final reopened = await AnimatorGraphSession.open(
        'hero.animator.json',
        root: root,
      );
      addTearDown(reopened.dispose);
      expect(reopened.graph.value.toJson(), graph.toJson());
      await reopened.save();
      expect(file.readAsStringSync(), written);
    });

    test('a version-1 graph, opened and saved unchanged, is the same file '
        'and still version 1', () async {
      const graph = AnimatorGraph(
        entry: 'idle',
        states: [
          AnimatorState(name: 'idle'),
          AnimatorState(name: 'run', x: 200),
        ],
        transitions: [AnimatorTransition(from: 'idle', to: 'run')],
      );
      final file = File('$root/v1.animator.json')
        ..writeAsStringSync(graph.encode());
      final before = file.readAsStringSync();
      expect(AnimatorGraph.versionOf(jsonDecode(before) as Map), 1);
      final s = await AnimatorGraphSession.open('v1.animator.json', root: root);
      addTearDown(s.dispose);
      await s.save();
      expect(file.readAsStringSync(), before);
    });

    test('a path outside the project is not written', () async {
      final s = session()..addState(0, 0, clip: 'idle');
      await expectLater(
        s.save(to: '../escaped.animator.json'),
        throwsA(isA<FileSystemException>()),
      );
      expect(File('$root/../escaped.animator.json').existsSync(), isFalse);
    });

    // A package's assets, keyed `packages/<name>/…`: one in pub's shared
    // cache (read-only), and one checked out beside the project.
    void packages() {
      void package(String folder, String file) {
        Directory('$root/$folder/assets').createSync(recursive: true);
        File(
          '$root/$folder/pubspec.yaml',
        ).writeAsStringSync('name: x\nflutter:\n  assets:\n    - assets/\n');
        File('$root/$folder/assets/$file').writeAsStringSync(
          const AnimatorGraph(states: [AnimatorState(name: 'theirs')]).encode(),
        );
      }

      package('.pub-cache/hosted/kit-1.0.0', 'g.animator.json');
      package('kits/mine', 'g.animator.json');
      Directory('$root/game/.dart_tool').createSync(recursive: true);
      File('$root/game/.dart_tool/package_config.json').writeAsStringSync(
        '{"configVersion": 2, "packages": ['
        '{"name": "kit", "rootUri": "../../.pub-cache/hosted/kit-1.0.0/"},'
        '{"name": "mine", "rootUri": "../../kits/mine/"}]}',
      );
    }

    test("a package's graph is read from the package, and one in pub's "
        'cache is not written', () async {
      packages();
      final cached = await AnimatorGraphSession.open(
        'packages/kit/assets/g.animator.json',
        root: '$root/game',
      );
      addTearDown(cached.dispose);
      expect(cached.graph.value.stateNamed('theirs'), isNotNull);
      expect(cached.message.value, contains('read-only'));
      cached.addState(0, 0, clip: 'mine');
      await expectLater(cached.save(), throwsA(isA<FileSystemException>()));
      expect(
        File(
          '$root/.pub-cache/hosted/kit-1.0.0/assets/g.animator.json',
        ).readAsStringSync(),
        isNot(contains('mine')),
      );

      // A package checked out beside the project is the developer's own:
      // written where it is.
      final own = await AnimatorGraphSession.open(
        'packages/mine/assets/g.animator.json',
        root: '$root/game',
      );
      addTearDown(own.dispose);
      expect(own.message.value, isNull);
      own.addState(0, 0, clip: 'mine');
      await own.save();
      expect(
        File('$root/kits/mine/assets/g.animator.json').readAsStringSync(),
        contains('mine'),
      );
    });
  });

  test('two saves asked for at once are written one after the other, the '
      'later last', () async {
    final s = session()..addState(0, 0, clip: 'a');
    final first = s.save(to: 'g.animator.json');
    s.addState(0, 0, clip: 'b');
    final second = s.save(to: 'g.animator.json');
    await Future.wait([first, second]);
    final saved = AnimatorGraph.parse(
      File('$root/g.animator.json').readAsStringSync(),
    );
    expect(saved.stateNamed('b'), isNotNull);
    expect(s.isDirty, isFalse);
    expect(File('$root/g.animator.json.saving').existsSync(), isFalse);
  });
}
