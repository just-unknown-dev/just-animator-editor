// The Animator during a play-test: the game's animator lit on the canvas,
// the Live pane setting its parameters, its events listed, a picker when
// several run the graph — and the templates a new graph starts from.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_editor_core/kit.dart' show EditorToggle;
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_animator_editor/src/editor/animator_machine_view.dart';
import 'package:just_animator_editor/src/preview/animator_parameter_controls.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../support/fake_live_feed.dart';

const _path = 'hero.animator.json';

const _graph = AnimatorGraph(
  parameters: [
    AnimatorParameter(name: 'running', type: AnimatorParameterType.bool),
    AnimatorParameter(name: 'jump', type: AnimatorParameterType.trigger),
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

Future<AnimatorGraphEditorState> _open(
  WidgetTester tester,
  FakeLiveFeed? feed,
) async {
  tester.view
    ..physicalSize = const Size(1500, 900)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final key = GlobalKey<AnimatorGraphEditorState>();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AnimatorGraphEditor(key: key, root: '.', live: feed),
      ),
    ),
  );
  await tester.pump();
  return key.currentState!;
}

AnimatorLiveLight? _light(WidgetTester tester) =>
    tester.widget<AnimatorMachineView>(find.byType(AnimatorMachineView)).light;

void main() {
  testWidgets("a running game's animator lights the canvas, and the Live "
      'pane sets its parameters for this run only', (tester) async {
    final feed = FakeLiveFeed();
    final editor = await _open(tester, feed);
    final s = editor.session!
      ..apply(_graph)
      ..path = _path;
    await tester.pump(const Duration(milliseconds: 60));
    expect(_light(tester), isNull, reason: 'nothing runs it');
    expect(find.text('LIVE'), findsNothing);

    final hero = feed.run(_path, s.graph.value, 'Hero');
    await tester.pump(const Duration(milliseconds: 60));
    expect(_light(tester)!.path, 'idle');
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text('● LIVE  Hero · idle'), findsOneWidget);

    await tester.tap(_paneToggle);
    await tester.pump();
    expect(hero.parameters['running'], true, reason: 'a runtime write');
    await tester.tap(find.text('Fire'));
    expect(hero.parameters['jump'], true);
    feed.step('Hero', 1 / 60);
    await tester.pump(const Duration(milliseconds: 60));
    expect(_light(tester)!.path, 'run');
    expect(
      s.graph.value.parameters.first.defaultValue,
      isNull,
      reason: 'the graph is not changed',
    );

    feed.events['Hero'] = [
      const AnimatorLiveEvent(
        instance: 'Hero',
        layer: 0,
        path: 'run',
        name: 'footstep',
        at: 0,
      ),
    ];
    feed.now = 0.2;
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('footstep  ·  run'), findsOneWidget);

    await tester.tap(find.byTooltip('Shut the Live pane'));
    await tester.pump();
    expect(find.text('LIVE'), findsNothing);
    expect(_light(tester)!.path, 'run', reason: 'still lit');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with several running the graph, one is picked from the '
      'header; Simulate takes over from the game', (tester) async {
    final feed = FakeLiveFeed();
    final editor = await _open(tester, feed);
    final s = editor.session!
      ..apply(_graph)
      ..path = _path;
    feed
      ..run(_path, s.graph.value, 'A')
      ..run(_path, s.graph.value, 'B', state: 'run');
    await tester.pump(const Duration(milliseconds: 60));
    expect(editor.liveInstance!.label, 'A', reason: "the feed's first");
    expect(find.text('● LIVE  A · idle'), findsOneWidget);
    editor.pickInstance('B');
    await tester.pump();
    expect(_light(tester)!.path, 'run');

    editor.toggleSimulate();
    await tester.pump();
    expect(find.text('SIMULATE'), findsOneWidget);
    expect(find.text('LIVE'), findsNothing);
    expect(_light(tester), isNull, reason: 'the simulation has not stepped');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a new graph offers templates; one picked fills it', (
    tester,
  ) async {
    final editor = await _open(tester, null);
    expect(find.text('Start from'), findsOneWidget);
    await tester.tap(find.text('2-D character'));
    await tester.pump();
    expect(find.text('Start from'), findsNothing);
    final g = editor.session!.graph.value;
    expect(g.states.map((s) => s.name), containsAll(['idle', 'run', 'jump']));
    expect(g.parameters.map((p) => p.name), contains('speed'));
    await tester.pumpWidget(const SizedBox());
  });
}

/// The switch of the pane's one bool parameter — not the Parameters tab's.
final _paneToggle = find.descendant(
  of: find.byType(AnimatorParameterControls),
  matching: find.byType(EditorToggle),
);
