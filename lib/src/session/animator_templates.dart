import 'package:just_game_engine/just_game_engine.dart';

/// What a new animator can start from, offered on its empty canvas.
enum AnimatorTemplate {
  /// Nothing: states come from the canvas's menu or the Clips tab.
  empty(
    'Empty',
    'Nothing yet: add states from the canvas menu, or drag clips in from '
        'the Clips tab.',
  ),

  /// A platformer's hero: idle, run, jump, fall and hurt.
  character2D(
    '2-D character',
    'Idle, run, jump, fall and hurt, chosen by speed, vertical speed and '
        'grounded — a platformer hero on a sprite atlas.',
  ),

  /// A 3-D character: walk and run blended by speed, a jump, and an
  /// upper-body Action layer for attacks.
  locomotion3D(
    '3-D locomotion',
    'Idle, walk and run blended by speed, a jump, and an Action layer '
        'that plays an attack over them — for a model with clips.',
  );

  const AnimatorTemplate(this.label, this.description);

  /// Its name, on its button.
  final String label;

  /// What it holds.
  final String description;

  /// The graph it makes, its clips from [atlasPath] (an atlas or a model;
  /// may be empty, to name later).
  AnimatorGraph build({String atlasPath = ''}) => switch (this) {
    empty => AnimatorGraph(atlasPath: atlasPath),
    character2D => _character2D(atlasPath),
    locomotion3D => _locomotion3D(atlasPath),
  };

  static AnimatorGraph _character2D(String atlasPath) => AnimatorGraph(
    atlasPath: atlasPath,
    parameters: const [
      AnimatorParameter(name: 'speed', binding: 'speedX'),
      // The engine's +Y is down: a jump rises with vy below zero.
      AnimatorParameter(name: 'vy', binding: 'velocityY'),
      AnimatorParameter(name: 'grounded', type: AnimatorParameterType.bool),
      AnimatorParameter(name: 'hurt', type: AnimatorParameterType.trigger),
    ],
    entry: 'idle',
    states: const [
      AnimatorState(name: 'idle', clip: 'idle', x: 300, y: 40),
      AnimatorState(
        name: 'run',
        clip: 'run',
        x: 540,
        y: 40,
        events: [AnimatorEvent(name: 'footstep', at: 0.5)],
      ),
      AnimatorState(name: 'jump', clip: 'jump', loop: false, x: 300, y: 200),
      AnimatorState(name: 'fall', clip: 'fall', x: 540, y: 200),
      AnimatorState(name: 'hurt', clip: 'hurt', loop: false, x: 420, y: 340),
    ],
    transitions: [
      const AnimatorTransition(from: 'idle', to: 'run', conditions: [_moving]),
      const AnimatorTransition(from: 'run', to: 'idle', conditions: [_still]),
      for (final from in const ['idle', 'run'])
        AnimatorTransition(from: from, to: 'jump', conditions: const [_rising]),
      for (final from in const ['idle', 'run', 'jump'])
        AnimatorTransition(
          from: from,
          to: 'fall',
          conditions: const [_falling],
        ),
      for (final (to, speed) in const [('idle', _still), ('run', _moving)])
        for (final from in const ['jump', 'fall'])
          AnimatorTransition(
            from: from,
            to: to,
            conditions: [_grounded, speed],
          ),
      const AnimatorTransition(
        from: '*',
        to: 'hurt',
        priority: 10,
        conditions: [AnimatorCondition(parameter: 'hurt', value: true)],
      ),
      const AnimatorTransition(
        from: 'hurt',
        to: 'idle',
        hasExitTime: true,
        exitTime: 1,
      ),
    ],
  );

  static const _grounded = AnimatorCondition(
    parameter: 'grounded',
    value: true,
  );
  static const _moving = AnimatorCondition(
    parameter: 'speed',
    op: AnimatorOp.greater,
    value: 20,
  );
  static const _still = AnimatorCondition(
    parameter: 'speed',
    op: AnimatorOp.lessOrEqual,
    value: 20,
  );
  static const _rising = AnimatorCondition(
    parameter: 'vy',
    op: AnimatorOp.less,
    value: -10,
  );
  static const _falling = AnimatorCondition(
    parameter: 'vy',
    op: AnimatorOp.greater,
    value: 10,
  );

  static AnimatorGraph _locomotion3D(String atlasPath) => AnimatorGraph(
    atlasPath: atlasPath,
    parameters: const [
      AnimatorParameter(name: 'speed', binding: 'speed'),
      AnimatorParameter(
        name: 'grounded',
        type: AnimatorParameterType.bool,
        defaultValue: true,
      ),
      AnimatorParameter(name: 'jump', type: AnimatorParameterType.trigger),
      AnimatorParameter(name: 'attack', type: AnimatorParameterType.trigger),
    ],
    entry: 'Locomotion',
    states: const [
      AnimatorState(
        name: 'Locomotion',
        x: 300,
        y: 60,
        blend: AnimatorBlendTree(
          parameter: 'speed',
          motions: [
            AnimatorBlendMotion(clip: 'idle'),
            AnimatorBlendMotion(clip: 'walk', threshold: 1.5),
            AnimatorBlendMotion(clip: 'run', threshold: 5),
          ],
        ),
      ),
      AnimatorState(name: 'Jump', clip: 'jump', loop: false, x: 540, y: 60),
    ],
    transitions: const [
      AnimatorTransition(
        from: '*',
        to: 'Jump',
        duration: 0.1,
        conditions: [AnimatorCondition(parameter: 'jump', value: true)],
      ),
      AnimatorTransition(
        from: 'Jump',
        to: 'Locomotion',
        hasExitTime: true,
        exitTime: 0.9,
        duration: 0.2,
        conditions: [AnimatorCondition(parameter: 'grounded', value: true)],
      ),
    ],
    layers: const [
      AnimatorLayer(
        // Give it a mask (the spine, say) for the legs to go on running.
        name: 'Action',
        machine: AnimatorMachine(
          entry: 'None',
          states: [
            AnimatorState(name: 'None', empty: true, x: 300, y: 60),
            AnimatorState(
              name: 'Attack',
              clip: 'attack',
              loop: false,
              x: 540,
              y: 60,
              windows: [AnimatorWindow(name: 'hit', from: 0.3, to: 0.55)],
            ),
          ],
          transitions: [
            AnimatorTransition(
              from: 'None',
              to: 'Attack',
              duration: 0.1,
              conditions: [AnimatorCondition(parameter: 'attack', value: true)],
            ),
            AnimatorTransition(
              from: 'Attack',
              to: 'None',
              hasExitTime: true,
              exitTime: 1,
              duration: 0.15,
            ),
          ],
        ),
      ),
    ],
  );
}
