// The graphs a new animator starts from: sound as files, free of serious
// problems, and doing what they say when run.
import 'dart:math' show Random;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_game_engine/just_game_engine.dart';

const _clips = AnimatorClipLengths({
  'idle': 1,
  'run': 0.6,
  'walk': 1,
  'jump': 0.5,
  'fall': 0.5,
  'hurt': 0.4,
  'attack': 0.8,
});

void main() {
  for (final t in AnimatorTemplate.values) {
    test('${t.label}: reads back as written, with no serious problem', () {
      final g = t.build(atlasPath: 'assets/x.json');
      expect(g.atlasPath, 'assets/x.json');
      expect(AnimatorGraph.parse(g.encode()).encode(), g.encode());
      expect(
        AnimatorChecks.of(g).where((p) => p.serious).map((p) => p.message),
        isEmpty,
      );
    });
  }

  test('the 2-D character runs, jumps, falls, lands and is hurt', () {
    final g = AnimatorTemplate.character2D.build();
    final r = AnimatorRuntime(g, random: Random(1));
    final p = <String, Object>{
      for (final param in g.parameters) param.name: param.initialValue,
    };
    String at() => r.step(p, 1 / 60, clips: _clips).base.path;
    p['grounded'] = true;
    expect(at(), 'idle');
    p['speed'] = 60.0;
    expect(at(), 'run');
    p
      ..['grounded'] = false
      ..['vy'] = -200.0;
    expect(at(), 'jump');
    p['vy'] = 150.0;
    expect(at(), 'fall');
    p
      ..['grounded'] = true
      ..['vy'] = 0.0
      ..['speed'] = 0.0;
    expect(at(), 'idle');
    p['hurt'] = true;
    expect(at(), 'hurt');
    expect(p['hurt'], false);
  });

  test('the 3-D locomotion blends by speed, and attacks on its Action '
      'layer', () {
    final g = AnimatorTemplate.locomotion3D.build();
    final r = AnimatorRuntime(g, random: Random(1));
    final p = <String, Object>{
      for (final param in g.parameters) param.name: param.initialValue,
    };
    var out = r.step(p, 1 / 60, clips: _clips);
    expect(out.base.path, 'Locomotion');
    expect(out.layers[1].path, 'None');
    p
      ..['speed'] = 5.0
      ..['attack'] = true;
    out = r.step(p, 1 / 60, clips: _clips);
    expect(out.base.heaviest!.clip, 'run');
    expect(out.layers[1].path, 'Attack');
    expect(out.layers[1].name, 'Action');
  });
}
