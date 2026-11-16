// The Animator window: going into a sub-machine and back by the
// breadcrumb, the Layers tab, the canvas's menu, Delete on what is
// selected, a clip dropped as a state, and a state played mirrored.
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_animator_editor/src/editor/animator_machine_view.dart';
import 'package:just_game_engine/just_game_engine.dart' show AnimatorMask;

Future<AnimatorGraphSession> _open(WidgetTester tester) async {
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
  return key.currentState!.session!;
}

void main() {
  testWidgets("a layer's mask: a file from the project, Rig Studio to edit "
      "it, the model's space; a missing file is a problem", (tester) async {
    final s = await _open(tester);
    s.maskFiles.value = const ['assets/masks/upper.bonemask.json'];
    final asked = <String?>[];
    s.editMask = (path) {
      asked.add(path);
      return path != null;
    };
    await tester.tap(find.text('Layers'));
    await tester.pump();
    await tester.tap(find.text('Add layer'));
    await tester.pump();
    expect(find.text('none: the bones below'), findsOneWidget);
    s.updateLayer(
      1,
      s.graph.value.layers.single.copyWith(
        mask: const AnimatorMask(asset: 'assets/masks/upper.bonemask.json'),
      ),
    );
    await tester.pump();
    expect(find.text('upper.bonemask.json'), findsOneWidget);
    expect(find.text('Bones'), findsNothing, reason: 'the file decides');
    await tester.tap(find.text('Edit…'));
    await tester.pump();
    expect(asked, ['assets/masks/upper.bonemask.json']);
    await tester.tap(find.text("turned in the model's space (3-D)"));
    await tester.pump();
    expect(s.graph.value.layers.single.mask.meshSpace, isTrue);
    expect(
      AnimatorChecks.of(s.graph.value, maskFiles: const []).map(
        (p) => p.message,
      ),
      contains(contains('which is not in the project')),
    );
    expect(
      AnimatorChecks.of(s.graph.value, maskFiles: s.maskFiles.value).map(
        (p) => p.message,
      ),
      isNot(contains(contains('which is not in the project'))),
    );
    // No Rig Studio: a new mask can't be made here.
    s.updateLayer(
      1,
      s.graph.value.layers.single.copyWith(mask: const AnimatorMask()),
    );
    await tester.pump();
    await tester.tap(find.text('New…'));
    await tester.pump();
    expect(asked.last, isNull);
    expect(s.message.value, contains('Rig Studio'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a double-click opens a sub-machine; the breadcrumb comes '
      'back', (tester) async {
    final s = await _open(tester);
    s.addMachine(300, 200);
    await tester.pump();
    expect(find.text('Machine'), findsWidgets);
    final at = tester.getCenter(find.text('Machine').first);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(at);
    await tester.pump();
    expect(s.focus.value.machine, 'Machine');
    expect(find.text('Base Layer'), findsWidgets);
    await tester.tap(find.text('Base Layer').last);
    await tester.pump();
    expect(s.focus.value.machine, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a layer made a slot plays actions; states on it are named '
      'among the problems', (tester) async {
    final s = await _open(tester);
    await tester.tap(find.text('Layers'));
    await tester.pump();
    await tester.tap(find.text('Add layer'));
    await tester.pump();
    await tester.tap(find.text('A slot for actions (montages)'));
    await tester.pump();
    expect(s.graph.value.layers.single.slot, isTrue);
    expect(
      AnimatorChecks.of(s.graph.value).map((p) => p.message),
      contains(contains('is a slot: its states never play')),
      reason: 'a new layer has an empty state',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the Layers tab adds a layer and shows it', (tester) async {
    final s = await _open(tester);
    await tester.tap(find.text('Layers'));
    await tester.pump();
    await tester.tap(find.text('Add layer'));
    await tester.pump();
    expect(s.graph.value.layers.single.name, 'Layer');
    expect(s.focus.value.layer, 1);
    expect(find.text('empty'), findsWidgets, reason: 'its empty state shows');
    await tester.tap(find.text('Base Layer').first);
    await tester.pump();
    expect(s.focus.value.layer, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("the canvas's menu adds a state where it was opened; Delete "
      'takes the selection away', (tester) async {
    final s = await _open(tester);
    final view = tester.getRect(find.byType(AnimatorMachineView));
    final at = view.topLeft + const Offset(500, 300);
    await tester.tapAt(at, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add state'));
    await tester.pumpAndSettle();
    expect(s.machine.states.single.name, 'state');
    expect(s.selection.value, const AnimatorGraphSelection.state('state'));
    await tester.tapAt(tester.getCenter(find.text('state').first));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(s.machine.states, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a clip dragged from the Clips tab onto the graph is a state '
      'that plays it', (tester) async {
    final s = await _open(tester);
    s.clips.value = const ['run', 'idle'];
    await tester.pump();
    await tester.tap(find.text('Clips'));
    await tester.pump();
    final view = tester.getRect(find.byType(AnimatorMachineView));
    await tester.drag(
      find.text('run').first,
      view.center - tester.getCenter(find.text('run').first),
    );
    await tester.pumpAndSettle();
    expect(s.machine.states.single.clipName, 'run');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a state played mirrored, from its inspector', (tester) async {
    final s = await _open(tester);
    s.addState(300, 60, clip: 'punch');
    await tester.pump();
    final mirror = find.textContaining('Mirrored: left and right swapped');
    expect(mirror, findsOneWidget);
    await tester.tap(mirror);
    await tester.pump();
    expect(s.machine.states.single.mirror, isTrue);
    expect(s.machine.states.single.playedClip, 'punch~mirror');
    await tester.pumpWidget(const SizedBox());
  });
}
