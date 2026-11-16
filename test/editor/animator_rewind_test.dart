// The rewind debugger: a recording keeps the newest frames and skips a
// paused game's; the editor's feed records an animator while a play-test
// runs and keeps it after; the window scrubs through it, lighting the
// moment scrubbed to, during the game and after it has stopped.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_animator_editor/src/editor/animator_machine_view.dart';
import 'package:just_animator_editor/src/module/animator_live_feed.dart';
import 'package:just_editor_core/just_editor_core.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../support/fake_live_feed.dart';

const _path = 'hero.animator.json';

const _graph = AnimatorGraph(
  parameters: [
    AnimatorParameter(name: 'speed'),
    AnimatorParameter(name: 'running', type: AnimatorParameterType.bool),
  ],
  entry: 'idle',
  states: [
    AnimatorState(name: 'idle'),
    AnimatorState(name: 'run', x: 300),
  ],
  transitions: [
    AnimatorTransition(
      from: 'idle',
      to: 'run',
      conditions: [AnimatorCondition(parameter: 'running', value: true)],
    ),
  ],
);

const _clips = AnimatorClipLengths({'idle': 1, 'run': 1});

AnimatorFrame _frame(double at, AnimatorRuntime r, Map<String, Object> p) =>
    AnimatorFrame.of(at, r.step(p, 0.1, clips: _clips), p);

void main() {
  test('a recording keeps the newest frames, and none for a paused game', () {
    final rec = AnimatorRecording(capacity: 3);
    final r = AnimatorRuntime(_graph);
    final p = <String, Object>{'speed': 0.0, 'running': false};
    for (var i = 0; i < 5; i++) {
      rec.add(_frame(i * 0.1, r, p));
    }
    expect(rec.length, 3);
    expect(rec.start, closeTo(0.2, 1e-9), reason: 'the oldest went');
    expect(rec.end, closeTo(0.4, 1e-9));
    rec.add(AnimatorFrame.of(0.5, r.output, p));
    expect(rec.end, closeTo(0.4, 1e-9), reason: 'nothing moved: paused');
    expect(rec.frameAt(0.35)!.at, closeTo(0.3, 1e-9));
    expect(rec.frameAt(0)!.at, closeTo(0.2, 1e-9), reason: 'before: oldest');
    rec.clear();
    expect(rec.isEmpty, isTrue);
    expect(rec.frameAt(1), isNull);
  });

  test("the editor's feed records while a play-test runs, and keeps it "
      'after', () {
    final module = AnimatorEditorModule();
    final scope = EditorScope(world: World()..initialize(), modules: [module]);
    addTearDown(scope.dispose);
    final feed = module.liveFeedOf(scope) as ScopeAnimatorLiveFeed;
    final animator = AnimatorComponent(graphPath: _path);
    final runtime = AnimatorRuntime(_graph);
    final p = animator.parameters..addAll({'speed': 0.0, 'running': false});
    animator.output = runtime.step(p, 0.1, clips: _clips);
    scope.world.createEntity(name: 'Hero').addComponent(animator);

    scope.isPlayTesting.value = true;
    feed.playStateChanged();
    final hero = feed.instancesOf(_path).single;
    expect(feed.isRecording(hero.id), isFalse);
    feed.record(hero, on: true);
    feed.update();
    p['running'] = true;
    animator.output = runtime.step(p, 0.1, clips: _clips);
    feed.update();
    feed.update(); // the game paused: nothing new
    final rec = feed.recordingOf(hero.id)!;
    expect(rec.length, 2);
    expect(rec[1].layers.first.path, 'run');
    expect(rec[1].parameters['running'], true);

    scope.isPlayTesting.value = false;
    feed.playStateChanged();
    expect(feed.isRecording(hero.id), isFalse);
    expect(feed.recordingOf(hero.id)!.length, 2, reason: 'kept to scrub');
    scope.isPlayTesting.value = true;
    feed.playStateChanged();
    expect(feed.recordingOf(hero.id), isNull, reason: 'a new run');
  });

  testWidgets('the window records, scrubs back, and scrubs on after the '
      'game stops', (tester) async {
    tester.view
      ..physicalSize = const Size(1500, 1000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final feed = FakeLiveFeed();
    final key = GlobalKey<AnimatorGraphEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatorGraphEditor(key: key, root: '.', live: feed),
        ),
      ),
    );
    await tester.pump();
    final editor = key.currentState!;
    final s = editor.session!
      ..apply(_graph)
      ..path = _path;
    final hero = feed.run(_path, s.graph.value, 'Hero');
    await tester.pump(const Duration(milliseconds: 60));

    await tester.tap(find.byTooltip(RegExp('^Record it')));
    await tester.pump();
    expect(feed.recording, {'Hero'});
    feed.recordFrame(); // idle, at 0
    hero.parameters['running'] = true;
    feed
      ..now = 1
      ..step('Hero', 0.1)
      ..recordFrame(); // run, at 1
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.textContaining('REWIND'), findsOneWidget);
    AnimatorLiveLight? light() => tester
        .widget<AnimatorMachineView>(find.byType(AnimatorMachineView))
        .light;
    expect(light()!.path, 'run');

    editor.scrubTo(0.5);
    await tester.pump();
    expect(light()!.path, 'idle', reason: 'as it was then');
    expect(find.textContaining('-1.00 s'), findsOneWidget, reason: 'its frame');
    await tester.tap(find.byTooltip('Back to the game, as it runs'));
    await tester.pump();
    expect(editor.scrubAt, isNull);
    expect(light()!.path, 'run');

    // The game stops: the recording stays to scrub.
    feed.running.clear();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('RECORDED'), findsOneWidget);
    editor.scrubTo(0);
    await tester.pump();
    expect(light()!.path, 'idle');
    await tester.pumpWidget(const SizedBox());
  });
}
