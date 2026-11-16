// The session beyond one flat machine: where it is (a layer, a sub-machine
// in it), editing there, the other nodes, links from the canvas's own
// nodes, layers, and what is selected — deleted, copied, pasted,
// duplicated, moved together.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_game_engine/just_game_engine.dart';

AnimatorGraphSession _session() => AnimatorGraphSession(
  const AnimatorGraph(
    parameters: [
      AnimatorParameter(name: 'go', type: AnimatorParameterType.bool),
    ],
  ),
);

void main() {
  group('where the session is', () {
    test('a sub-machine is gone into and come out of; edits land there', () {
      final s = _session();
      final loco = s.addMachine(100, 100);
      expect(s.graph.value.entry, loco, reason: 'the first node is the entry');
      s.enterMachine(loco);
      expect(s.focus.value.machine, loco);
      s
        ..addState(0, 0, clip: 'idle')
        ..addState(200, 0, clip: 'run')
        ..addTransition('idle', 'run');
      final inside = s.graph.value.machines.single;
      expect(inside.states.map((x) => x.name), ['idle', 'run']);
      expect(inside.entry, 'idle');
      expect(inside.transitions.single.to, 'run');
      expect(s.graph.value.states, isEmpty, reason: 'nothing at the top');
      s.up();
      expect(s.focus.value.machine, isEmpty);
      expect(s.machine.machines.single.name, loco);
    });

    test('a rename inside a sub-machine follows the paths above it', () {
      final s = _session()..addState(0, 0, clip: 'air');
      final loco = s.addMachine(100, 100);
      s
        ..enterMachine(loco)
        ..addState(0, 0, clip: 'run')
        ..up()
        ..addTransition('air', '$loco/run')
        ..enterMachine(loco);
      s.updateState(
        'run',
        s.machine.stateNamed('run')!.copyWith(name: 'sprint'),
      );
      expect(s.graph.value.transitions.single.to, '$loco/sprint');
      expect(
        s.machine.stateNamed('sprint')!.clipName,
        'run',
        reason: 'its clip',
      );
      s.up();
      s.renameNode(loco, 'Ground');
      expect(s.graph.value.transitions.single.to, 'Ground/sprint');
      expect(s.graph.value.entry, 'air');
      expect(s.graph.value.validate(), isEmpty);
    });

    test('undo back past a sub-machine\'s making leaves it for the top', () {
      final s = _session();
      final m = s.addMachine(0, 0);
      s.enterMachine(m);
      s.undo();
      expect(s.focus.value, const AnimatorFocus());
    });
  });

  group('the other nodes', () {
    test('conduits, aliases and comments are made, named and removed with '
        'what named them', () {
      final s = _session()
        ..addState(0, 0, clip: 'idle')
        ..addState(0, 100, clip: 'run');
      final c = s.addConduit(100, 50);
      final a = s.addAlias(200, 50, states: ['idle']);
      s
        ..addTransition('idle', c)
        ..addTransition(c, 'run')
        ..addTransition(a, 'run')
        ..addComment(-10, -10, text: 'legs');
      expect(s.machine.conduitNamed(c), isNotNull);
      expect(s.machine.aliasNamed(a)!.states, ['idle']);
      expect(s.machine.comments.single.text, 'legs');
      s.renameNode(c, 'pick');
      expect(s.machine.transitions.map((t) => '${t.from}>${t.to}'), [
        'idle>pick',
        'pick>run',
        '$a>run',
      ]);
      s.removeNodes({'idle'}, comments: {0});
      expect(s.machine.transitions.map((t) => '${t.from}>${t.to}'), [
        'pick>run',
        '$a>run',
      ]);
      expect(s.machine.aliasNamed(a)!.states, isEmpty);
      expect(s.machine.comments, isEmpty);
    });

    test('links from Entry set the entry, then add entry transitions; '
        'Any State and the Exit too', () {
      final s = _session()
        ..addState(0, 0, clip: 'a')
        ..addState(0, 100, clip: 'b');
      s.editMachine((m) => m.copyWith(entry: ''));
      s.link(AnimatorGraphSession.entryNode, 'b');
      expect(s.machine.entry, 'b');
      s.link(AnimatorGraphSession.entryNode, 'a');
      expect(s.machine.entryTransitions.single.to, 'a');
      expect(
        s.selection.value,
        const AnimatorGraphSelection.entryTransition(0),
      );
      s.link(anyStateNode, 'a');
      expect(s.machine.transitions.last.isFromAny, isTrue);
      s.link('a', AnimatorGraphSelection.exitNode);
      expect(s.machine.transitions.last.toExit, isTrue);
      s.link('a', AnimatorGraphSession.entryNode);
      expect(s.message.value, contains('Nothing leads into Entry'));
    });
  });

  group('layers', () {
    test('are added (shown, with an empty state), changed, moved and '
        'removed', () {
      final s = _session()..addState(0, 0, clip: 'idle');
      s.addLayer(name: 'Upper');
      expect(s.focus.value.layer, 1);
      expect(s.layer.name, 'Upper');
      expect(s.machine.stateNamed('empty')!.empty, isTrue);
      s.addState(0, 100, clip: 'strike');
      expect(
        s.graph.value.layers.single.machine.stateNamed('strike'),
        isNotNull,
      );
      expect(
        s.graph.value.stateNamed('strike'),
        isNull,
        reason: 'not the base',
      );
      s.addLayer(name: 'Face');
      s.updateLayer(
        2,
        s.graph.value
            .layerAt(2)
            .copyWith(weight: 0.5, mask: const AnimatorMask(bones: ['head'])),
      );
      s.moveLayer(2, 1);
      expect(s.graph.value.layers.map((l) => l.name), ['Face', 'Upper']);
      expect(s.focus.value.layer, 1, reason: 'Face is still shown');
      s.updateLayer(1, s.graph.value.layerAt(1).copyWith(name: 'Upper'));
      expect(s.message.value, contains('a name of its own'));
      s.removeLayer(1);
      expect(s.graph.value.layers.single.name, 'Upper');
      expect(s.focus.value, const AnimatorFocus());
    });
  });

  group('what is selected', () {
    late AnimatorGraphSession s;
    setUp(() {
      s = _session()
        ..addState(0, 0, clip: 'a')
        ..addState(200, 0, clip: 'b')
        ..addState(400, 0, clip: 'c')
        ..addTransition('a', 'b')
        ..addTransition('b', 'c');
    });

    test('Shift-clicks add and take away', () {
      s
        ..select(const AnimatorGraphSelection.state('a'))
        ..select(const AnimatorGraphSelection.state('b'), additive: true);
      expect(s.picked, hasLength(2));
      s.select(const AnimatorGraphSelection.state('a'), additive: true);
      expect(s.picked, {const AnimatorGraphSelection.state('b')});
    });

    test('Delete takes it all away, as one step', () {
      s.selectAll([
        const AnimatorGraphSelection.state('c'),
        const AnimatorGraphSelection.transition('a', 'b'),
      ]);
      s.deleteSelection();
      expect(s.machine.states.map((x) => x.name), ['a', 'b']);
      expect(s.machine.transitions, isEmpty);
      s.undo();
      expect(s.machine.states, hasLength(3));
      expect(s.machine.transitions, hasLength(2));
    });

    test('copied and pasted, names that are taken are new and the '
        'transitions among them follow', () {
      s.selectAll([
        const AnimatorGraphSelection.state('a'),
        const AnimatorGraphSelection.state('b'),
      ]);
      final text = s.copySelection();
      expect(s.paste(text, 0, 300), 2);
      final names = s.machine.states.map((x) => x.name).toList();
      expect(names, ['a', 'b', 'c', 'a2', 'b2']);
      expect(s.machine.stateNamed('a2')!.y, 300);
      expect(s.machine.stateNamed('a2')!.clipName, 'a', reason: 'its clip');
      expect(s.machine.transitions.map((t) => '${t.from}>${t.to}'), [
        'a>b',
        'b>c',
        'a2>b2',
      ], reason: 'b → c left out: c was not copied');
      expect(s.picked, {
        const AnimatorGraphSelection.state('a2'),
        const AnimatorGraphSelection.state('b2'),
      });
      expect(s.paste('not a copy', 0, 0), 0);
    });

    test('duplicated beside itself', () {
      s.select(const AnimatorGraphSelection.state('c'));
      expect(s.duplicateSelection(), 1);
      expect(s.machine.stateNamed('c2')!.x, 440);
    });

    test('moved together, by one step', () {
      s.moveNodes({'a', 'b'}, 10, 0, commit: false);
      s.moveNodes({'a', 'b'}, 30, 5, commit: false);
      s.moveNodes({'a', 'b'}, 40, 8, commit: true);
      expect(
        [s.machine.stateNamed('a')!.x, s.machine.stateNamed('b')!.x],
        [40, 240],
      );
      s.undo();
      expect(s.machine.stateNamed('a')!.x, 0);
    });

    test('the second of two transitions between the same states stays '
        'selected through an edit', () {
      s.editMachine(
        (m) => m.copyWith(
          transitions: [
            ...m.transitions,
            const AnimatorTransition(from: 'a', to: 'b', priority: 1),
          ],
        ),
      );
      final second = AnimatorGraphSelection.ofIndex(s.machine, 2);
      expect(second.nth, 1);
      s.select(second);
      s.updateTransition(2, s.machine.transitions[2].copyWith(priority: 5));
      expect(s.selection.value, second);
      expect(s.selection.value!.transitionInMachine(s.machine), 2);
    });
  });

  test("the clip problems cover every layer's states and blends", () {
    final s = AnimatorGraphSession(
      const AnimatorGraph(
        states: [
          AnimatorState(name: 'idle'),
          AnimatorState(
            name: 'move',
            blend: AnimatorBlendTree(
              motions: [AnimatorBlendMotion(clip: 'walk')],
            ),
          ),
        ],
        layers: [
          AnimatorLayer(
            name: 'Upper',
            machine: AnimatorMachine(
              states: [
                AnimatorState(name: 'none', empty: true),
                AnimatorState(name: 'strike'),
              ],
            ),
          ),
        ],
      ),
    );
    s.clips.value = const ['idle'];
    expect(s.clipProblems(), [
      'State "move" blends "walk", which the clip source does not have.',
      'Upper: State "strike" plays "strike", which the clip source does not '
          'have.',
    ]);
  });

  test('numbers a file cannot hold are found in sub-machines and layers', () {
    expect(
      AnimatorGraphSession.nonFiniteField(
        const AnimatorGraph(
          machines: [
            AnimatorMachine(
              name: 'M',
              states: [AnimatorState(name: 's', speed: double.infinity)],
            ),
          ],
        ),
      ),
      'State "M/s": Speed is Infinity',
    );
    expect(
      AnimatorGraphSession.nonFiniteField(
        const AnimatorGraph(
          layers: [AnimatorLayer(name: 'Up', weight: double.nan)],
        ),
      ),
      'Layer "Up": weight is NaN',
    );
  });
}
