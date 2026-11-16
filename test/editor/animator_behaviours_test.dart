// State behaviours in the Animator: added from the registry the game
// gives, their settings edited (a default is not written), and one the game
// does not register named among the problems.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_game_engine/just_game_engine.dart';

class _Hold extends AnimatorBehaviour {
  const _Hold();

  @override
  String get label => 'Hold still';

  @override
  List<AnimatorBehaviourParam> get params => const [
    AnimatorBehaviourParam(
      'jump',
      FieldTypes.boolean,
      defaultValue: false,
      description: 'Hold jumping too',
    ),
  ];
}

void main() {
  final registry = AnimatorBehaviours()..register('kit.hold', const _Hold());

  test('a behaviour nothing registers is a problem, not a serious one', () {
    const g = AnimatorGraph(
      entry: 'a',
      states: [
        AnimatorState(
          name: 'a',
          behaviours: [
            AnimatorStateBehaviour(id: 'kit.hold'),
            AnimatorStateBehaviour(id: 'kit.gone'),
          ],
        ),
      ],
    );
    final problems = AnimatorChecks.of(
      g,
      behaviours: registry,
    ).where((p) => p.message.contains('register')).toList();
    expect(problems.single.message, contains('"kit.gone"'));
    expect(problems.single.serious, isFalse);
    expect(problems.single.node, 'a');
    expect(
      AnimatorChecks.of(g).where((p) => p.message.contains('register')),
      isEmpty,
      reason: 'without a registry nothing is known to be missing',
    );
  });

  testWidgets('the inspector adds one from the registry and edits its '
      'settings', (tester) async {
    tester.view
      ..physicalSize = const Size(1500, 2600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey<AnimatorGraphEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatorGraphEditor(key: key, root: '.', behaviours: registry),
        ),
      ),
    );
    await tester.pump();
    final s = key.currentState!.session!
      ..apply(
        const AnimatorGraph(
          entry: 'attack',
          states: [AnimatorState(name: 'attack')],
        ),
      )
      ..select(const AnimatorGraphSelection.state('attack'));
    await tester.pump();
    expect(find.text('BEHAVIOURS — run game code'), findsOneWidget);
    await tester.tap(
      find.byTooltip('Run code as the state is entered, played and left'),
    );
    await tester.pump();
    AnimatorState attack() => s.graph.value.stateNamed('attack')!;
    expect(attack().behaviours.single.id, 'kit.hold');
    expect(find.text('Hold still'), findsOneWidget, reason: 'its label');

    await tester.tap(find.text('Hold jumping too'));
    await tester.pump();
    expect(attack().behaviours.single.params, {'jump': true});
    await tester.tap(find.text('Hold jumping too'));
    await tester.pump();
    expect(
      attack().behaviours.single.params,
      isEmpty,
      reason: 'back at its default: not written',
    );

    await tester.tap(find.byTooltip('Remove').last);
    await tester.pump();
    expect(attack().behaviours, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
