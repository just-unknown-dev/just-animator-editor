// The graph run without the game: it starts in the entry, steps at the
// world's fixed step whatever the frame, takes triggers, waits for clip
// lengths before an exit time, and starts over when the graph changes —
// keeping what was set by hand.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_game_engine/just_game_engine.dart';

AnimatorGraph _graph({bool withJump = true}) => AnimatorGraph(
  parameters: [
    const AnimatorParameter(name: 'speed'),
    if (withJump)
      const AnimatorParameter(
        name: 'jump',
        type: AnimatorParameterType.trigger,
      ),
  ],
  entry: 'idle',
  states: const [
    AnimatorState(name: 'idle'),
    AnimatorState(name: 'run'),
    AnimatorState(name: 'jump'),
  ],
  transitions: [
    const AnimatorTransition(
      from: 'idle',
      to: 'run',
      conditions: [
        AnimatorCondition(parameter: 'speed', op: AnimatorOp.greater, value: 1),
      ],
    ),
    if (withJump)
      const AnimatorTransition(
        from: '*',
        to: 'jump',
        conditions: [AnimatorCondition(parameter: 'jump', value: true)],
      ),
    const AnimatorTransition(
      from: 'jump',
      to: 'idle',
      hasExitTime: true,
      exitTime: 1,
    ),
  ],
);

void main() {
  late AnimatorGraphSession session;
  late AnimatorSimulation sim;

  setUp(() {
    session = AnimatorGraphSession(_graph(), root: '.');
    sim = AnimatorSimulation(session);
  });

  tearDown(() {
    sim.dispose();
    session.dispose();
  });

  test('a step starts it in the entry, the parameters at their defaults', () {
    expect(sim.output, isNull);
    sim.stepOnce();
    expect(sim.pathOf(0), 'idle');
    expect(sim.parameters, {'speed': 0.0, 'jump': false});
    expect(sim.time, closeTo(AnimatorSimulation.step, 1e-9));
  });

  test('it runs only while playing, a fixed step at a time, at its speed', () {
    final steps = <double>[];
    sim.addStepListener((_, dt) => steps.add(dt));
    sim.advance(0.5);
    expect(sim.output, isNull, reason: 'not playing');
    sim.setPlaying(true);
    steps.clear();
    // Frames of 7 ms: the steps still come at the world's fixed step.
    for (var i = 0; i < 70; i++) {
      sim.advance(0.007);
    }
    expect(steps, everyElement(AnimatorSimulation.step));
    expect(sim.time, closeTo(0.49, AnimatorSimulation.step));
    sim.speed = 2;
    final before = sim.time;
    for (var i = 0; i < 50; i++) {
      sim.advance(0.01);
    }
    expect(sim.time - before, closeTo(1.0, AnimatorSimulation.step));
    sim.setPlaying(false);
    final paused = sim.time;
    sim.advance(1);
    expect(sim.time, paused);
  });

  test('a trigger fired is taken and switched off; a number moves it on', () {
    sim.stepOnce();
    sim.set('speed', 2.0);
    sim.stepOnce();
    expect(sim.pathOf(0), 'run');
    sim.fire('jump');
    expect(sim.parameters['jump'], true);
    sim.stepOnce();
    expect(sim.pathOf(0), 'jump');
    expect(sim.parameters['jump'], false);
  });

  test("an exit time waits for the clip's length, then is reached", () {
    sim.fire('jump');
    sim.stepOnce();
    sim.stepOnce();
    expect(sim.pathOf(0), 'jump');
    for (var i = 0; i < 90; i++) {
      sim.stepOnce();
    }
    expect(sim.pathOf(0), 'jump', reason: 'no length known: held');
    session.clipLengths.value = {'idle': 1, 'run': 1, 'jump': 0.5};
    var steps = 0;
    while (sim.pathOf(0) == 'jump' && steps < 200) {
      sim.stepOnce();
      steps++;
    }
    expect(sim.pathOf(0), 'idle');
    expect(steps, lessThanOrEqualTo(32), reason: 'half a second of steps');
  });

  test('a change to the graph starts it over, keeping the values set by '
      'hand that still have a parameter', () {
    var told = 0;
    sim.addListener(() => told++);
    sim.set('speed', 2.0);
    for (var i = 0; i < 10; i++) {
      sim.stepOnce();
    }
    expect(sim.pathOf(0), 'run');
    told = 0;
    session.apply(_graph(withJump: false));
    expect(told, greaterThan(0));
    expect(sim.time, 0);
    expect(sim.pathOf(0), 'idle', reason: 'back in the entry');
    expect(sim.parameters, {'speed': 2.0}, reason: 'jump is gone');
    sim.stepOnce();
    expect(sim.pathOf(0), 'run');
  });

  test('restart goes back to the entry, the parameters as they are', () {
    sim.set('speed', 2.0);
    sim.stepOnce();
    sim.stepOnce();
    expect(sim.pathOf(0), 'run');
    sim.restart();
    expect(sim.time, 0);
    expect(sim.pathOf(0), 'idle');
    expect(sim.parameters['speed'], 2.0);
  });
}
