// The Animator's 3-D stage on a device that only records: the graph's
// model loads and plays, drawn frame after frame with its trail over it,
// and nothing asks for a repaint while a frame paints (an error that,
// thrown every frame, froze the editor).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_animator_editor/src/preview/animator_model_stage.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_graphics_engine/just_graphics_engine.dart'
    show NullGpuDevice, Renderer3D, rendererNullShaders;
import 'package:just_graphics_engine/testing.dart' show mannequinGlb;

int _presents(NullGpuDevice device) =>
    device.log.where((e) => e == 'submit+present').length;

void main() {
  testWidgets('the model played and drawn every frame, no repaint asked '
      'mid-paint', (tester) async {
    late Directory dir;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('animator_stage_');
      final model = File('${dir.path}/assets/models/m.glb');
      await model.create(recursive: true);
      await model.writeAsBytes(mannequinGlb());
    });
    final root = dir.path.replaceAll('\\', '/');
    final session = AnimatorGraphSession(
      const AnimatorGraph(
        atlasPath: 'assets/models/m.glb',
        entry: 'walk',
        states: [AnimatorState(name: 'walk', clip: 'walk')],
      ),
      root: root,
    );
    final simulation = AnimatorSimulation(session);
    final device = NullGpuDevice(shaders: rendererNullShaders);
    final renderer = (await tester.runAsync(
      () => Renderer3D.tryCreate(device: device),
    ))!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 400,
            child: AnimatorModelStage(
              session: session,
              simulation: simulation,
              renderer: renderer,
            ),
          ),
        ),
      ),
    );
    // The model is read and uploaded in the background, then drawn.
    bool drawn() => device.log.any((e) => e.startsWith('drawIndexed'));
    for (var i = 0; i < 100 && !drawn(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(drawn(), isTrue, reason: 'the model is drawn');
    final before = _presents(device);
    for (var i = 0; i < 6; i++) {
      simulation.stepOnce();
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.takeException(), isNull);
    expect(_presents(device), greaterThan(before), reason: 'drawn each frame');
    await tester.pumpWidget(const SizedBox());
    simulation.dispose();
    session.dispose();
    await tester.runAsync(() => dir.delete(recursive: true));
  });
}
