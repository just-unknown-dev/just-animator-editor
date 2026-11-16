// The animator graph editor on screen: its header, the graph, the
// inspector, the live state, its keys after typing.

import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_animator_editor/src/editor/animator_machine_view.dart';

import '../support/fake_live_feed.dart';

void main() {
  testWidgets('its header: full screen beside close, a dot while unsaved, '
      'and the host asked before it goes', (tester) async {
    tester.view
      ..physicalSize = const Size(1400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey<AnimatorGraphEditorState>();
    final fullScreen = ValueNotifier(false);
    addTearDown(fullScreen.dispose);
    Future<bool> Function()? guard;
    var closed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatorGraphEditor(
            key: key,
            root: '.',
            fullScreen: fullScreen,
            onToggleFullScreen: () => fullScreen.value = !fullScreen.value,
            onClose: () => closed++,
            setCloseGuard: (g) => guard = g,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Animator'), findsOneWidget);
    expect(
      tester.getRect(find.byTooltip('Fill the editor')).left,
      lessThan(tester.getRect(find.byTooltip('Close')).left),
    );
    await tester.tap(find.byTooltip('Fill the editor'));
    expect(fullScreen.value, isTrue);

    expect(guard, isNotNull);
    expect(await guard!(), isTrue, reason: 'nothing to lose yet');
    expect(find.byTooltip('Not saved'), findsNothing);

    key.currentState!.session!.addState(300, 60, clip: 'idle');
    await tester.pump();
    expect(find.byTooltip('Not saved'), findsOneWidget);

    // Unsaved: the host's question is the close button's — and Cancel stays.
    final answer = guard!();
    await tester.pump();
    expect(find.text('Save changes to this animator?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(await answer, isFalse);
    expect(closed, 0);

    await tester.pumpWidget(const SizedBox());
    expect(guard, isNull, reason: 'gone with it');
  });

  testWidgets('after typing in a field, a click on the graph takes the '
      'keys back: Ctrl+Z undoes the edit', (tester) async {
    tester.view
      ..physicalSize = const Size(1400, 800)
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
    final s = key.currentState!.session!..addState(300, 60, clip: 'idle');
    await tester.pump();
    final speed = find.widgetWithText(TextField, '1.0');
    await tester.tap(speed, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.enterText(speed, '2');
    await tester.pump();
    // A click on an empty part of the graph leaves the field — which keeps
    // the speed — and hands the keys back to the editor.
    final graph = tester.getRect(find.byType(AnimatorMachineView));
    await tester.tapAt(
      graph.topLeft + Offset(graph.width / 2, graph.height - 160),
      kind: PointerDeviceKind.mouse,
    );
    // Past the double-click's wait, so the tap is a tap.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(s.graph.value.stateNamed('idle')!.speed, 2);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(s.graph.value.stateNamed('idle')!.speed, 1, reason: 'undone');
    await tester.pumpWidget(const SizedBox());
    // On a desktop a click outside a field leaves it.
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('the graph on screen: nodes, a transition by clicking, the '
      'inspector, the live state', (tester) async {
    tester.view
      ..physicalSize = const Size(1400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey<AnimatorGraphEditorState>();
    final feed = FakeLiveFeed();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatorGraphEditor(key: key, root: '.', live: feed),
        ),
      ),
    );
    await tester.pump();
    final s = key.currentState!.session!
      ..addState(300, 60, clip: 'idle')
      ..addState(520, 200, clip: 'run')
      ..addParameter(name: 'speed', binding: 'speedX');
    await tester.pump();
    expect(find.text('Entry'), findsOneWidget);
    expect(find.text('Any State'), findsOneWidget);
    expect(find.text('idle'), findsWidgets);

    // The out pin on "idle" — the one nearest its name — then a click
    // on "run".
    final idle = tester.getCenter(find.text('idle').first);
    final arrows = find.byTooltip('Start a transition from here').evaluate();
    final arrow = arrows
        .map((e) => tester.getCenter(find.byWidget(e.widget)))
        .reduce((a, b) => (a - idle).distance < (b - idle).distance ? a : b);
    await tester.tapAt(arrow);
    await tester.pump();
    await tester.tap(find.text('run').first);
    await tester.pump();
    expect(s.graph.value.transitions.single.from, 'idle');
    expect(s.graph.value.transitions.single.to, 'run');
    expect(find.text('idle  →  run'), findsOneWidget, reason: 'inspector');

    await tester.tap(find.byTooltip('Add a condition'));
    await tester.pump();
    expect(
      s.graph.value.transitions.single.conditions.single.parameter,
      'speed',
    );

    // A running game lights its state; nothing is saved, so no path yet —
    // give the session one to be asked about.
    s.path = 'hero.animator.json';
    feed.run(s.path!, s.graph.value, 'Hero', state: 'run');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('● LIVE  Hero · run'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  group('in a project folder', () {
    late String root;
    setUp(() {
      final dir = Directory.systemTemp.createTempSync('animator_guards');
      root = dir.path.replaceAll(r'\', '/');
      addTearDown(() => dir.deleteSync(recursive: true));
    });

    testWidgets('a node dragged with several moves to a frame keeps up', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1400, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final key = GlobalKey<AnimatorGraphEditorState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatorGraphEditor(key: key, root: root),
          ),
        ),
      );
      await tester.pump();
      final s = key.currentState!.session!..addState(300, 60, clip: 'idle');
      await tester.pump();

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('idle').first),
      );
      await gesture.moveBy(const Offset(30, 0)); // past the drag slop
      await tester.pump();
      // Five moves before the next frame: 80 px in all, a whole number of
      // the canvas's 8 px snap.
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(10, 0));
      }
      await tester.pump();
      expect(s.graph.value.stateNamed('idle')!.x, 300 + 80);
      await gesture.up();
      await tester.pump();
      expect(s.canUndo, isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a new graph is offered a free name, and asks before it '
        'replaces another', (tester) async {
      tester.view
        ..physicalSize = const Size(1400, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final taken = File('$root/assets/animators/character.animator.json')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{"entry":"theirs"}');
      final key = GlobalKey<AnimatorGraphEditorState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatorGraphEditor(key: key, root: root),
          ),
        ),
      );
      await tester.pump();
      key.currentState!.session!.addState(300, 60, clip: 'idle');
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(field).controller!.text, 'character_2');
      await tester.enterText(field, 'character');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Replace character.animator.json?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(taken.readAsStringSync(), '{"entry":"theirs"}');
      expect(key.currentState!.session!.path, isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
