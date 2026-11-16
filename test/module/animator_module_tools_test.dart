// What the module adds beyond the Animator window: the override set
// workspace, the actions each file gets, "Create Animator from its clips",
// the Animator component's Edit button and summary, the bindings check,
// and the live feed on the editor's world.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_animator_editor/src/module/animator_live_feed.dart';
import 'package:just_editor_core/just_editor_core.dart';
import 'package:just_game_engine/just_game_engine.dart';

const _graph = AnimatorGraph(
  parameters: [
    AnimatorParameter(name: 'speed', binding: 'speedX'),
    AnimatorParameter(name: 'mood', binding: 'nobodyReadsThis'),
  ],
  entry: 'idle',
  states: [
    AnimatorState(name: 'idle'),
    AnimatorState(name: 'run'),
  ],
);

void main() {
  late Directory dir;
  late String root;
  late AnimatorEditorModule module;
  late EditorScope scope;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('animator_module');
    root = dir.path.replaceAll('\\', '/');
    module = AnimatorEditorModule();
    scope = EditorScope(
      world: World()..initialize(),
      modules: [module],
      projectRoot: root,
    );
  });

  tearDown(() {
    scope.dispose();
    dir.deleteSync(recursive: true);
  });

  void write(String path, String text) => (File(
    '$root/$path',
  )..createSync(recursive: true)).writeAsStringSync(text);

  List<String> actionsFor(String path, {bool isDirectory = false}) => [
    for (final a in module.assetActions)
      if (a.appliesTo(path, isDirectory: isDirectory)) a.id,
  ];

  test('override sets have a workspace; each file gets what fits it', () {
    final sets = module.workspaces[1];
    expect(sets.id, AnimatorEditorModule.overrideWorkspaceId);
    expect(sets.matchOf('assets/a/goblin.animoverride.json'), greaterThan(0));
    expect(sets.matchOf('assets/a/hero.animator.json'), 0);
    expect(
      module.workspaces.first.matchOf('assets/a/goblin.animoverride.json'),
      0,
    );
    expect(actionsFor('assets/animators/hero.animator.json'), [
      'animator_editor.edit',
      'animator_editor.new_override',
    ]);
    expect(actionsFor('assets/a/goblin.animoverride.json'), [
      'animator_editor.edit_override',
    ]);
    expect(actionsFor('assets/sprites/hero.json'), [
      'animator_editor.from_clips',
    ]);
    expect(actionsFor('assets/models/hero.glb'), [
      'animator_editor.from_clips',
    ]);
    expect(actionsFor('assets/scenes/level.scene.json'), isEmpty);
    expect(actionsFor('assets/a/slash.animaction.json'), [
      'animator_editor.edit_action',
    ]);
    expect(
      actionsFor('assets/a', isDirectory: true),
      containsAll(['animator_editor.new', 'animator_editor.new_action']),
    );
    final actions = module.workspaces[2];
    expect(actions.id, AnimatorEditorModule.actionWorkspaceId);
    expect(actions.matchOf('assets/a/slash.animaction.json'), greaterThan(0));
    expect(module.dataFileSuffixes, contains('.animaction.json'));
    expect(module.dataFileSuffixes, contains('.animoverride.json'));
  });

  testWidgets('New override set opens a new set on the graph, saved beside '
      'it', (tester) async {
    module.assetActions
        .firstWhere((a) => a.id == 'animator_editor.new_override')
        .run(scope, 'assets/a/g.animator.json');
    final open = scope.activeWorkspace.value!;
    expect(open.definition.id, AnimatorEditorModule.overrideWorkspaceId);
    late Widget built;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          built = open.definition.build(
            context,
            WorkspaceContext(scope: scope, path: open.path, onClose: () {}),
          );
          return const SizedBox();
        },
      ),
    );
    final editor = built as AnimatorOverrideSetEditor;
    expect(editor.path, isNull);
    expect(editor.graphPath, 'assets/a/g.animator.json');
    expect(editor.newSetFolder, 'assets/a');
    expect(editor.root, root);
  });

  test("Create Animator from its clips makes a state for each of an atlas's "
      'clips, and opens it', () async {
    write(
      'assets/sprites/goblin.json',
      jsonEncode({
        'frames': {
          for (var i = 0; i < 4; i++)
            'f$i.png': {
              'frame': {'x': i, 'y': 0, 'w': 1, 'h': 1},
              'duration': 100,
            },
        },
        'meta': {
          'app': 'just_sprite_editor (aseprite-compatible)',
          'frameTags': [
            {'name': 'idle', 'from': 0, 'to': 1},
            {'name': 'attack', 'from': 2, 'to': 3},
          ],
        },
      }),
    );
    // A graph of that name already: the new one takes another.
    write('assets/animators/goblin.animator.json', _graph.encode());
    final path = await module.createFromClips(
      scope,
      'assets/sprites/goblin.json',
    );
    expect(path, 'assets/animators/goblin_2.animator.json');
    final made = AnimatorGraph.parse(File('$root/$path').readAsStringSync());
    expect(made.atlasPath, 'assets/sprites/goblin.json');
    expect(made.states.map((s) => s.name), ['idle', 'attack']);
    expect(scope.activeWorkspace.value!.path, path);

    expect(
      await module.createFromClips(scope, 'assets/sprites/none.json'),
      isNull,
      reason: 'no clips: nothing made',
    );
  });

  testWidgets("the Animator component's Edit button opens its graph; its "
      'summary names the graph and the state', (tester) async {
    final extras = module.componentExtras.single;
    expect(extras.type, 'AnimatorComponent');
    final animator = AnimatorComponent(
      graphPath: 'assets/animators/hero.animator.json',
    )..currentState = 'run';
    expect(extras.summary!(animator), 'hero · run');
    expect(extras.summary!(AnimatorComponent()), 'no graph');

    late BuildContext inside;
    await tester.pumpWidget(
      EditorScopeProvider(
        scope: scope,
        child: Builder(
          builder: (context) {
            inside = context;
            return const SizedBox();
          },
        ),
      ),
    );
    final edit = extras.actions.single;
    await edit.run(inside, animator);
    expect(
      scope.activeWorkspace.value!.path,
      'assets/animators/hero.animator.json',
    );
    await edit.run(
      inside,
      AnimatorComponent(graphPath: 'assets/a/goblin.animoverride.json'),
    );
    expect(
      scope.activeWorkspace.value!.definition.id,
      AnimatorEditorModule.overrideWorkspaceId,
    );
    await edit.run(inside, AnimatorComponent());
    expect(scope.activeWorkspace.value!.path, 'assets/animators/');
  });

  test('the check names parameters bound to nothing, and sets borrowing a '
      'graph that is not there', () {
    final files = {
      'g.animator.json': _graph.encode(),
      'lost.animoverride.json': const AnimatorOverrideSet(
        graphPath: 'gone.animator.json',
      ).encode(),
    };
    scope.world
        .createEntity(name: 'Hero')
        .addComponent(AnimatorComponent(graphPath: 'g.animator.json'));
    scope.world
        .createEntity(name: 'Goblin')
        .addComponent(AnimatorComponent(graphPath: 'lost.animoverride.json'));
    final problems = AnimatorEditorModule.unboundParameters(
      ValidationContext(
        scope: scope,
        projectRoot: root,
        fileExists: files.containsKey,
        readText: (p) => files[p],
      ),
    );
    expect(problems, hasLength(2));
    final unbound = problems.firstWhere((p) => p.entity!.name == 'Hero');
    expect(unbound.message, contains('"mood" to "nobodyReadsThis"'));
    expect(unbound.message, isNot(contains('speedX')), reason: 'built in');
    final lost = problems.firstWhere((p) => p.entity!.name == 'Goblin');
    expect(lost.severity, ProblemSeverity.error);
    expect(lost.message, contains('gone.animator.json'));
  });

  group('the live feed', () {
    late ScopeAnimatorLiveFeed feed;
    setUp(() => feed = module.liveFeedOf(scope) as ScopeAnimatorLiveFeed);

    Entity running(String name, String path) {
      final animator = AnimatorComponent(graphPath: path);
      animator.output = AnimatorRuntime(_graph).step(animator.parameters, 0);
      return scope.world.createEntity(name: name)..addComponent(animator);
    }

    test('lists the animators running a graph, directly or through a set, '
        'the selected one first — only while a play-test runs', () {
      write(
        'assets/a/goblin.animoverride.json',
        const AnimatorOverrideSet(
          graphPath: 'assets/a/g.animator.json',
        ).encode(),
      );
      running('Hero', 'assets/a/g.animator.json');
      final goblin = running('Goblin', 'assets/a/goblin.animoverride.json');
      running('Other', 'assets/a/other.animator.json');
      // Not run yet: nothing decided, nothing to show.
      scope.world
          .createEntity(name: 'Idle')
          .addComponent(
            AnimatorComponent(graphPath: 'assets/a/g.animator.json'),
          );

      expect(feed.instancesOf('assets/a/g.animator.json'), isEmpty);
      scope.isPlayTesting.value = true;
      expect(feed.instancesOf('assets/a/g.animator.json').map((i) => i.label), [
        'Hero',
        'Goblin',
      ]);
      scope.sceneState.selectedEntity.value = goblin;
      expect(feed.instancesOf('assets/a/g.animator.json').map((i) => i.label), [
        'Goblin',
        'Hero',
      ]);
      expect(
        feed.instancesOf('assets/a/g.animator.json').first.animator,
        same(goblin.getComponent<AnimatorComponent>()),
      );
    });

    test('follows the world\'s animator system, and forgets events when a '
        'play-test starts', () {
      scope.world.addSystem(AnimatorSystem());
      feed.update();
      expect(feed.eventsOf(1), isEmpty);
      feed.playStateChanged();
      expect(feed.now, greaterThanOrEqualTo(0));
    });
  });
}
