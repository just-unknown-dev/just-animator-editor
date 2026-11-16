// The Simulate pane in the Animator window: it opens under the graph,
// sets parameters and fires triggers, plays the graph on its own clock,
// lights the simulated state on the canvas, and pauses when shut.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_editor_core/kit.dart' show EditorToggle;
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_animator_editor/src/editor/animator_machine_view.dart';
import 'package:just_animator_editor/src/preview/animator_parameter_controls.dart';
import 'package:just_animator_editor/src/preview/animator_model_stage.dart';
import 'package:just_animator_editor/src/preview/animator_skeleton_2d_stage.dart';
import 'package:just_animator_editor/src/preview/animator_sprite_stage.dart';
import 'package:just_game_engine/just_game_engine.dart';

const _graph = AnimatorGraph(
  parameters: [
    AnimatorParameter(name: 'speed'),
    AnimatorParameter(name: 'grounded', type: AnimatorParameterType.bool),
    AnimatorParameter(name: 'jump', type: AnimatorParameterType.trigger),
  ],
  entry: 'idle',
  states: [
    AnimatorState(name: 'idle'),
    AnimatorState(name: 'run', x: 300),
    AnimatorState(name: 'jump', y: 200),
  ],
  transitions: [
    AnimatorTransition(
      from: 'idle',
      to: 'run',
      conditions: [
        AnimatorCondition(parameter: 'speed', op: AnimatorOp.greater, value: 4),
      ],
    ),
    AnimatorTransition(
      from: '*',
      to: 'jump',
      conditions: [AnimatorCondition(parameter: 'jump', value: true)],
    ),
  ],
);

Future<AnimatorGraphEditorState> _open(WidgetTester tester) async {
  tester.view
    ..physicalSize = const Size(1500, 900)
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
  key.currentState!.session!.apply(_graph);
  await tester.pump();
  return key.currentState!;
}

String? _lit(WidgetTester tester) =>
    tester.widget<AnimatorMachineView>(find.byType(AnimatorMachineView)).live;

void main() {
  testWidgets('Simulate opens the pane, with a control for each parameter', (
    tester,
  ) async {
    final editor = await _open(tester);
    expect(find.text('SIMULATE'), findsNothing);
    await tester.tap(
      find.byTooltip('Simulate: run the graph here, without the game'),
    );
    await tester.pump();
    expect(find.text('SIMULATE'), findsOneWidget);
    expect(editor.simulation, isNotNull);
    expect(find.byType(Slider), findsOneWidget, reason: 'speed');
    expect(_paneToggle, findsOneWidget, reason: 'grounded');
    expect(find.text('Fire'), findsOneWidget, reason: 'jump');
    expect(
      find.text('Name an atlas in "Clips from" to see it play.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a step lights the entry; a trigger fired and played moves '
      'the light', (tester) async {
    final editor = await _open(tester);
    await tester.tap(
      find.byTooltip('Simulate: run the graph here, without the game'),
    );
    await tester.pump();
    expect(_lit(tester), isNull);
    await tester.tap(find.byTooltip('One step (1/60 s)'));
    await tester.pump();
    expect(_lit(tester), 'idle');

    await tester.tap(find.text('Fire'));
    await tester.pump();
    expect(editor.simulation!.parameters['jump'], true);
    expect(find.text('set'), findsOneWidget);

    await tester.tap(find.byTooltip('Play the graph'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    final sim = editor.simulation!;
    expect(sim.playing, isTrue);
    expect(sim.time, greaterThan(0.15));
    expect(_lit(tester), 'jump');
    expect(sim.parameters['jump'], false);

    await tester.tap(_paneToggle);
    await tester.pump();
    expect(sim.parameters['grounded'], true);

    // Shut, it pauses, and the canvas shows the game again.
    await tester.tap(find.byTooltip('Shut the Simulate pane'));
    await tester.pump();
    expect(sim.playing, isFalse);
    expect(editor.simulation, isNull);
    expect(_lit(tester), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a model plays on the 3-D stage, an atlas on the 2-D one; '
      'without Flutter GPU the 3-D stage says so', (tester) async {
    final editor = await _open(tester);
    await tester.tap(
      find.byTooltip('Simulate: run the graph here, without the game'),
    );
    await tester.pump();
    expect(find.byType(AnimatorSpriteStage), findsOneWidget);
    final s = editor.session!;
    s.apply(s.graph.value.copyWith(atlasPath: 'assets/models/hero.glb'));
    await tester.pump();
    expect(find.byType(AnimatorModelStage), findsOneWidget);
    s.apply(
      s.graph.value.copyWith(atlasPath: 'assets/skeletons/a.skeleton2d.json'),
    );
    await tester.pump();
    expect(find.byType(AnimatorSkeleton2DStage), findsOneWidget);
    s.apply(s.graph.value.copyWith(atlasPath: 'assets/models/hero.glb'));
    await tester.pump();
    // The renderer is asked for away from the frame; let it answer.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(
      find.textContaining(RegExp('3-D view|Flutter GPU|Could not load')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('One step (1/60 s)'));
    await tester.pump();
    expect(_lit(tester), 'idle', reason: 'it still simulates');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the slider covers what the graph tests the number against', (
    tester,
  ) async {
    final editor = await _open(tester);
    await tester.tap(
      find.byTooltip('Simulate: run the graph here, without the game'),
    );
    await tester.pump();
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.min, 0);
    expect(slider.max, greaterThan(4), reason: 'speed > 4 is tested');
    // Dragged to the far end: past the threshold, so it runs.
    await tester.drag(find.byType(Slider), const Offset(400, 0));
    await tester.pump();
    final speed = editor.simulation!.parameters['speed']! as double;
    expect(speed, greaterThan(4));
    await tester.tap(find.byTooltip('One step (1/60 s)'));
    await tester.pump();
    await tester.tap(find.byTooltip('One step (1/60 s)'));
    await tester.pump();
    expect(_lit(tester), 'run');
    await tester.pumpWidget(const SizedBox());
  });
}

/// The switch of the pane's one bool parameter — not the Parameters tab's.
final _paneToggle = find.descendant(
  of: find.byType(AnimatorParameterControls),
  matching: find.byType(EditorToggle),
);
