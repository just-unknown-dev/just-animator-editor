// The Animator's own checks, beyond what a graph's validate finds: each
// saying where it is, so the editor can go there.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_game_engine/just_game_engine.dart';

void main() {
  test('states nothing enters, ones that play once with no way out, and '
      'parameters nothing reads', () {
    const graph = AnimatorGraph(
      parameters: [AnimatorParameter(name: 'unused')],
      entry: 'idle',
      states: [
        AnimatorState(name: 'idle'),
        AnimatorState(name: 'lost'),
        AnimatorState(name: 'die', loop: false),
      ],
      transitions: [
        AnimatorTransition(from: 'idle', to: 'die', hasExitTime: true),
      ],
    );
    final found = AnimatorChecks.of(graph);
    final lost = found.firstWhere((p) => p.node == 'lost');
    expect(lost.message, contains('never entered'));
    expect(lost.at, const AnimatorFocus());
    expect(lost.serious, isFalse);
    expect(
      found.where((p) => p.node == 'die').single.message,
      contains('plays once and has no way out'),
    );
    expect(
      found.map((p) => p.message),
      contains('Parameter "unused" is not read by anything.'),
    );
  });

  test('a binding of the other kind, and a driver its binding writes '
      'over', () {
    const graph = AnimatorGraph(
      parameters: [AnimatorParameter(name: 'speed', binding: 'alive')],
      states: [
        AnimatorState(
          name: 'idle',
          speedParam: 'speed',
          drivers: [AnimatorDriver(parameter: 'speed', value: 1)],
        ),
      ],
    );
    final messages = [
      for (final p in AnimatorChecks.of(
        graph,
        bindings: AnimatorBindings.builtIn,
      ))
        p.message,
    ];
    expect(
      messages,
      contains(
        'Parameter "speed" is a float bound to "alive", which reads a bool.',
      ),
    );
    expect(messages.any((m) => m.contains('writes over every frame')), isTrue);
  });

  test('conduits leading round a loop, in a sub-machine, say where', () {
    const graph = AnimatorGraph(
      machines: [
        AnimatorMachine(
          name: 'M',
          states: [AnimatorState(name: 's')],
          conduits: [
            AnimatorConduit(name: 'a'),
            AnimatorConduit(name: 'b'),
          ],
          transitions: [
            AnimatorTransition(from: 's', to: 'a', hasExitTime: true),
            AnimatorTransition(from: 'a', to: 'b'),
            AnimatorTransition(from: 'b', to: 'a'),
          ],
        ),
      ],
    );
    final loop = AnimatorChecks.of(
      graph,
    ).firstWhere((p) => p.message.contains('loop of conduits'));
    expect(loop.at, const AnimatorFocus(machine: 'M'));
  });
}
