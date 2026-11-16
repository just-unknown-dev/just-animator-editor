// The module that puts the Animator in the game editor: what it offers for
// which files, where "New Animator" makes a graph, and what it hands the
// editor back.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_animator_editor/just_animator_editor.dart';
import 'package:just_editor_core/just_editor_core.dart';
import 'package:just_game_engine/just_game_engine.dart';

void main() {
  test('the module opens animator graphs, and only them', () {
    final module = AnimatorEditorModule();
    expect(module, isA<EditorModule>());
    final graph = module.workspaces.first;
    expect(graph.id, AnimatorEditorModule.workspaceId);
    expect(
      graph.matchOf('assets/animators/hero.animator.json'),
      greaterThan(0),
    );
    expect(graph.matchOf('assets/scenes/level.json'), 0);
    expect(graph.matchOf('assets/sprites/hero.json'), 0);
    expect(
      graph.order,
      lessThan(110),
      reason: 'it wins over an older Sprite Studio claiming the same files',
    );

    const path = 'assets/animators/hero.animator.json';
    expect(
      module.assetActions
          .where((a) => a.appliesTo(path, isDirectory: false))
          .map((a) => a.id),
      ['animator_editor.edit', 'animator_editor.new_override'],
    );
  });

  group('New Animator', () {
    late AnimatorEditorModule module;
    late EditorScope scope;
    setUp(() {
      module = AnimatorEditorModule();
      scope = EditorScope(world: World()..initialize(), modules: [module]);
      addTearDown(scope.dispose);
    });

    AssetAction action(String id) =>
        module.assetActions.firstWhere((a) => a.id == id);

    test('is offered on assets and any folder in it, not outside it', () {
      final a = action('animator_editor.new');
      expect(a.appliesTo('assets', isDirectory: true), isTrue);
      expect(a.appliesTo('assets/sprites', isDirectory: true), isTrue);
      expect(a.appliesTo('assets/animators/bosses', isDirectory: true), isTrue);
      expect(a.appliesTo('assets_old', isDirectory: true), isFalse);
      expect(a.appliesTo('lib', isDirectory: true), isFalse);
      expect(
        a.appliesTo('assets/a.animator.json', isDirectory: false),
        isFalse,
      );
    });

    testWidgets('makes the graph in the folder it was chosen on, and a '
        'save reloads the graph', (tester) async {
      final reloaded = <String>[];
      final built = <Widget>[];
      Future<void> buildOpen() async {
        final open = scope.activeWorkspace.value!;
        await tester.pumpWidget(
          Builder(
            builder: (context) {
              built.add(
                open.definition.build(
                  context,
                  WorkspaceContext(
                    scope: scope,
                    path: open.path,
                    onClose: () {},
                    reloadAssets: reloaded.add,
                  ),
                ),
              );
              return const SizedBox();
            },
          ),
        );
      }

      action('animator_editor.new').run(scope, 'assets/sprites/bosses');
      await buildOpen();
      final animator = built.last as AnimatorGraphEditor;
      expect(animator.path, isNull, reason: 'a new graph');
      expect(animator.newGraphFolder, 'assets/sprites/bosses');

      // Opened on nothing: the module's own folder.
      scope.openWorkspace(AnimatorEditorModule.workspaceId);
      await buildOpen();
      expect(
        (built.last as AnimatorGraphEditor).newGraphFolder,
        'assets/animators',
      );

      // A file opens the file.
      action('animator_editor.edit').run(scope, 'assets/a/g.animator.json');
      await buildOpen();
      expect(
        (built.last as AnimatorGraphEditor).path,
        'assets/a/g.animator.json',
      );

      // After a save, the editor reloads the graph its animators run.
      animator.onSaved!('a/g.animator.json');
      expect(reloaded, ['a/g.animator.json']);
    });
  });

  group('the toolbar button', () {
    late String root;
    late AnimatorEditorModule module;
    late EditorScope scope;
    setUp(() {
      final dir = Directory.systemTemp.createTempSync('animator_toolbar');
      root = dir.path.replaceAll(r'\', '/');
      addTearDown(() => dir.deleteSync(recursive: true));
      module = AnimatorEditorModule();
      scope = EditorScope(
        world: World()..initialize(),
        modules: [module],
        projectRoot: root,
      );
      addTearDown(scope.dispose);
    });

    void graph(String path) => File('$root/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{}');

    String? opened() => scope.activeWorkspace.value?.path;

    test('sits after the sprite, input and interface editors', () {
      final button = module.toolbarButtons.single;
      expect(button.order, 103);
      expect(button.slot, ToolbarSlot.playToolbar);
      expect(button.isActive!(scope), isFalse);
      scope.openWorkspace(AnimatorEditorModule.actionWorkspaceId);
      expect(button.isActive!(scope), isTrue, reason: 'its windows light it');
    });

    test("opens the selected entity's graph", () async {
      final hero = scope.world.createEntity(name: 'Hero')
        ..addComponent(
          AnimatorComponent(graphPath: 'assets/animators/hero.animator.json'),
        );
      scope.sceneState.selectedEntity.value = hero;
      await module.openFromToolbar(scope);
      expect(
        scope.activeWorkspace.value?.definition.id,
        AnimatorEditorModule.workspaceId,
      );
      expect(opened(), 'assets/animators/hero.animator.json');
    });

    test('with nothing selected: the project\'s first graph, the animators '
        'folder before the rest', () async {
      graph('assets/a_sprites/zz.animator.json');
      graph('assets/animators/run.animator.json');
      graph('assets/animators/idle.animator.json');
      await module.openFromToolbar(scope);
      expect(opened(), 'assets/animators/idle.animator.json');
    });

    test('the graph last opened comes back', () async {
      graph('assets/animators/idle.animator.json');
      graph('assets/animators/run.animator.json');
      module.lastGraph = 'assets/animators/run.animator.json';
      await module.openFromToolbar(scope);
      expect(opened(), 'assets/animators/run.animator.json');
      module.lastGraph = 'assets/animators/gone.animator.json';
      await module.openFromToolbar(scope);
      expect(opened(), 'assets/animators/idle.animator.json');
    });

    test(
      'in a project with no graph, a new one in the animators folder',
      () async {
        await module.openFromToolbar(scope);
        expect(opened(), 'assets/animators/');
      },
    );
  });
}
