import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_editor_core/just_editor_core.dart';
import 'package:just_game_engine/just_game_engine.dart' as jge;

import '../editor/editor.dart';
import '../session/session.dart';
import 'animator_live_feed.dart';

/// What the Animator's workspace was opened on: a graph to edit, or — a
/// path ending in `/`, which is how "New Animator" opens it on a folder —
/// the folder a new graph goes in. Both null when it was opened on nothing.
({String? file, String? folder}) _workspaceTarget(String? path) {
  if (path == null) return (file: null, folder: null);
  if (path.endsWith('/')) {
    return (file: null, folder: path.substring(0, path.length - 1));
  }
  return (file: path, folder: null);
}

/// What the override set workspace was opened on: a set to edit, or — a
/// path starting `new:`, which is how "New override set" opens it on a
/// graph — the graph a new set borrows, saved beside it.
({String? file, String graph, String? folder}) _overrideTarget(String? path) {
  if (path == null) return (file: null, graph: '', folder: null);
  if (path.startsWith(_newSet)) {
    final graph = path.substring(_newSet.length);
    final slash = graph.lastIndexOf('/');
    return (
      file: null,
      graph: graph,
      folder: slash < 0 ? null : graph.substring(0, slash),
    );
  }
  return (file: path, graph: '', folder: null);
}

const _newSet = 'new:';

bool _isModel(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.glb') || lower.endsWith('.gltf');
}

/// Whether [path] may be a sprite atlas: a `.json` with no kind of its own
/// before the ending (`hero.json`, not `level.scene.json`).
bool _mayBeAtlas(String path) {
  final name = path.split('/').last.toLowerCase();
  return name.endsWith('.json') && name.split('.').length == 2;
}

/// Adds the Animator to the editor: workspaces that open `.animator.json`
/// state machines, `.animoverride.json` override sets and `.animaction.json`
/// actions (montages); a button on the play toolbar, beside the sprite,
/// input and interface editors' ([openFromToolbar]); "Edit", "New
/// Animator", "New override set", "New action" and "Create Animator from
/// its clips" in the Assets dock; "Edit in Animator" on the Animator
/// component; a check of what the scene's animators bind their parameters
/// to; and, while a play-test runs, the game's animators lit in the open
/// graph.
///
/// Installed from the Asset Store it is registered for you (through the
/// generated `lib/editor/store_modules.g.dart`). In a project without the
/// store, hand it to the editor yourself:
///
/// ```dart
/// JustGameEditorPlugin.register(
///   engine: engine,
///   modules: [AnimatorEditorModule()],
/// );
/// ```
///
/// The workspaces draw in the editor's theme (`EditorTheme`), so they
/// follow the accent the user picks like the editor's own windows.
class AnimatorEditorModule extends EditorModule {
  /// The module, with new graphs made in [graphFolder] unless "New
  /// Animator" was chosen on another folder.
  AnimatorEditorModule({this.graphFolder = 'assets/animators'});

  /// Where a new graph is saved when no folder was chosen.
  final String graphFolder;

  /// The Animator's workspace.
  static const String workspaceId = 'animator.graph';

  /// The override set workspace.
  static const String overrideWorkspaceId = 'animator.override_set';

  /// The action workspace.
  static const String actionWorkspaceId = 'animator.action';

  /// Rig Studio's bone mask workspace (another plugin's): where a layer's
  /// mask file is edited, when the editor has it.
  static const String maskWorkspaceId = 'rig.mask';

  /// The workspace's order: below 110, the order an older Sprite Studio
  /// claimed `.animator.json` with, so this one opens the file even beside
  /// it.
  static const int workspaceOrder = 100;

  /// The toolbar button's order: after the sprite editor's brush (100),
  /// the input editor's pad (101) and the interface editor's (102).
  static const int toolbarOrder = 103;

  /// The graph the Animator last opened or saved, project-relative: what
  /// the toolbar opens when no selected entity names one.
  String? lastGraph;

  final Expando<ScopeAnimatorLiveFeed> _feeds = Expando('animatorLive');
  final List<ScopeAnimatorLiveFeed> _all = [];
  final StreamController<String> _assetChanges = StreamController.broadcast(
    sync: true,
  );

  /// The live feed on [scope]'s world: what the Animator lights while a
  /// play-test runs.
  AnimatorLiveFeed liveFeedOf(EditorScope scope) => _feedOf(scope);

  ScopeAnimatorLiveFeed _feedOf(EditorScope scope) =>
      _feeds[scope] ??= (ScopeAnimatorLiveFeed(scope)..also(_all.add));

  @override
  String get id => 'just.animator_editor';

  @override
  String get name => 'Animator';

  @override
  IconData? get icon => Icons.account_tree_outlined;

  @override
  List<String> get dataFileSuffixes => const [
    '.${AnimatorGraphSession.extension}',
    '.${AnimatorOverrideSetSession.extension}',
    '.${AnimatorActionSession.extension}',
  ];

  @override
  void onRegister(EditorModuleContext context) => _feedOf(context.scope);

  @override
  void onUpdate(double deltaTime) {
    for (final feed in _all) {
      feed.update();
    }
  }

  @override
  void onPlayStateChanged(bool playing) {
    for (final feed in _all) {
      feed.playStateChanged();
    }
  }

  @override
  void onAssetChanged(String path) {
    for (final feed in _all) {
      feed.assetChanged(path);
    }
    _assetChanges.add(path);
  }

  @override
  void dispose() {
    for (final feed in _all) {
      feed.dispose();
    }
    _all.clear();
    _assetChanges.close();
  }

  @override
  List<WorkspaceDefinition> get workspaces => [
    WorkspaceDefinition(
      id: workspaceId,
      label: 'Animator',
      icon: Icons.account_tree_outlined,
      order: workspaceOrder,
      fileExtensions: const [AnimatorGraphSession.extension],
      build: (context, workspace) {
        final target = _workspaceTarget(workspace.path);
        final scope = workspace.scope;
        if (target.file != null) lastGraph = target.file;
        return AnimatorGraphEditor(
          path: target.file,
          root: scope.projectRoot,
          newGraphFolder: target.folder ?? graphFolder,
          onClose: workspace.onClose,
          // Animators running this graph start over with the new one.
          onSaved: (path) {
            lastGraph = path;
            workspace.reloadAssets?.call(path);
          },
          live: _feedOf(scope),
          assetChanges: _assetChanges.stream,
          bindings: scope.context.animatorBindings,
          behaviours: scope.context.animatorBehaviours,
          // Bone masks are made in Rig Studio, when the editor has it.
          onEditMask: (mask) =>
              scope.openWorkspace(maskWorkspaceId, path: mask ?? 'new:'),
          fullScreen: workspace.fullScreen,
          onToggleFullScreen: workspace.onToggleFullScreen,
          setCloseGuard: workspace.setCloseGuard,
        );
      },
    ),
    WorkspaceDefinition(
      id: overrideWorkspaceId,
      label: 'Override set',
      icon: Icons.swap_horiz_rounded,
      order: workspaceOrder,
      fileExtensions: const [AnimatorOverrideSetSession.extension],
      build: (context, workspace) {
        final target = _overrideTarget(workspace.path);
        final scope = workspace.scope;
        return AnimatorOverrideSetEditor(
          path: target.file,
          graphPath: target.graph,
          root: scope.projectRoot,
          newSetFolder: target.folder ?? graphFolder,
          onClose: workspace.onClose,
          onSaved: (path) => workspace.reloadAssets?.call(path),
          fullScreen: workspace.fullScreen,
          onToggleFullScreen: workspace.onToggleFullScreen,
          setCloseGuard: workspace.setCloseGuard,
          assetChanges: _assetChanges.stream,
        );
      },
    ),
    WorkspaceDefinition(
      id: actionWorkspaceId,
      label: 'Action',
      icon: Icons.movie_filter_outlined,
      order: workspaceOrder,
      fileExtensions: const [AnimatorActionSession.extension],
      build: (context, workspace) {
        final target = _workspaceTarget(workspace.path);
        final scope = workspace.scope;
        return AnimatorActionEditor(
          path: target.file,
          root: scope.projectRoot,
          newActionFolder: target.folder ?? graphFolder,
          onClose: workspace.onClose,
          // Animators that read it play the new one from the next time.
          onSaved: (path) => workspace.reloadAssets?.call(path),
          fullScreen: workspace.fullScreen,
          onToggleFullScreen: workspace.onToggleFullScreen,
          setCloseGuard: workspace.setCloseGuard,
          assetChanges: _assetChanges.stream,
        );
      },
    ),
  ];

  @override
  List<ToolbarButton> get toolbarButtons => [
    ToolbarButton(
      id: 'animator_editor.open',
      icon: Icons.account_tree_outlined,
      tooltip: 'Animator: animation state machines',
      order: toolbarOrder,
      isActive: (scope) => const {
        workspaceId,
        overrideWorkspaceId,
        actionWorkspaceId,
      }.contains(scope.activeWorkspace.value?.definition.id),
      onPressed: (scope) => unawaited(openFromToolbar(scope)),
    ),
  ];

  /// What the toolbar's button opens: the graph the selected entity's
  /// Animator runs (an override set in its own window); else the graph
  /// last opened, while it is still there; else the project's first
  /// (`assets/animators/` before the rest of `assets/`); else a new one,
  /// in [graphFolder].
  Future<void> openFromToolbar(EditorScope scope) async {
    final selected = scope.sceneState.selectedEntity.value
        ?.getComponent<jge.AnimatorComponent>()
        ?.graphPath
        .trim();
    if (selected != null && selected.isNotEmpty) {
      scope.openWorkspace(
        jge.AnimatorOverrideSet.isOverrideSet(selected)
            ? overrideWorkspaceId
            : workspaceId,
        path: selected,
      );
      return;
    }
    final root = scope.projectRoot;
    final last = lastGraph;
    if (last != null && File('$root/$last').existsSync()) {
      scope.openWorkspace(workspaceId, path: last);
      return;
    }
    final first = await firstGraphIn(root, preferred: graphFolder);
    scope.openWorkspace(workspaceId, path: first ?? '$graphFolder/');
  }

  /// The first `.animator.json` under [root]'s `assets/`, project-relative
  /// — in [preferred] first, by name — or null when there is none.
  static Future<String?> firstGraphIn(
    String root, {
    String preferred = 'assets/animators',
  }) async {
    const ending = '.${AnimatorGraphSession.extension}';
    Future<String?> firstIn(String folder) async {
      final dir = Directory('$root/$folder');
      if (!await dir.exists()) return null;
      final found = <String>[];
      try {
        await for (final f in dir.list(recursive: true, followLinks: false)) {
          final path = f.path.replaceAll(r'\', '/');
          if (f is File && path.toLowerCase().endsWith(ending)) {
            found.add(path.substring(root.length + 1));
          }
        }
      } on FileSystemException {
        return null;
      }
      if (found.isEmpty) return null;
      found.sort();
      return found.first;
    }

    return await firstIn(preferred) ?? await firstIn('assets');
  }

  @override
  List<AssetAction> get assetActions => [
    AssetAction(
      id: 'animator_editor.edit',
      label: 'Edit in Animator',
      icon: Icons.account_tree_outlined,
      appliesTo: (path, {required isDirectory}) =>
          !isDirectory &&
          path.toLowerCase().endsWith('.${AnimatorGraphSession.extension}'),
      run: (scope, path) => scope.openWorkspace(workspaceId, path: path),
    ),
    AssetAction(
      id: 'animator_editor.edit_override',
      label: 'Edit override set',
      icon: Icons.swap_horiz_rounded,
      appliesTo: (path, {required isDirectory}) =>
          !isDirectory && jge.AnimatorOverrideSet.isOverrideSet(path),
      run: (scope, path) =>
          scope.openWorkspace(overrideWorkspaceId, path: path),
    ),
    AssetAction(
      id: 'animator_editor.new_override',
      label: 'New override set',
      icon: Icons.swap_horiz_rounded,
      order: 130,
      appliesTo: (path, {required isDirectory}) =>
          !isDirectory &&
          path.toLowerCase().endsWith('.${AnimatorGraphSession.extension}'),
      run: (scope, path) =>
          scope.openWorkspace(overrideWorkspaceId, path: '$_newSet$path'),
    ),
    AssetAction(
      id: 'animator_editor.edit_action',
      label: 'Edit action',
      icon: Icons.movie_filter_outlined,
      appliesTo: (path, {required isDirectory}) =>
          !isDirectory && jge.AnimatorAction.isAction(path),
      run: (scope, path) => scope.openWorkspace(actionWorkspaceId, path: path),
    ),
    AssetAction(
      id: 'animator_editor.new_action',
      label: 'New action (montage)',
      icon: Icons.movie_filter_outlined,
      order: 125,
      appliesTo: (path, {required isDirectory}) =>
          isDirectory && (path == 'assets' || path.startsWith('assets/')),
      run: (scope, path) =>
          scope.openWorkspace(actionWorkspaceId, path: '$path/'),
    ),
    AssetAction(
      id: 'animator_editor.new',
      label: 'New Animator',
      icon: Icons.add_link,
      order: 120,
      appliesTo: (path, {required isDirectory}) =>
          isDirectory && (path == 'assets' || path.startsWith('assets/')),
      run: (scope, path) => scope.openWorkspace(workspaceId, path: '$path/'),
    ),
    AssetAction(
      id: 'animator_editor.from_clips',
      label: 'Create Animator from its clips',
      icon: Icons.auto_awesome_motion_outlined,
      order: 140,
      appliesTo: (path, {required isDirectory}) =>
          !isDirectory && (_isModel(path) || _mayBeAtlas(path)),
      run: (scope, path) => createFromClips(scope, path),
    ),
  ];

  /// Makes a graph with a state for each clip of the atlas or model at
  /// [source] — Unity's drag-the-clips-in — saves it in [graphFolder]
  /// under a name no graph has yet, and opens it. Says so in the log when
  /// [source] has no clips. Returns where it was saved, or null.
  Future<String?> createFromClips(EditorScope scope, String source) async {
    final root = scope.projectRoot;
    final read = await AnimatorGraphSession.readClipsOf(root, source);
    if (read.names.isEmpty) {
      scope.log.log(
        'No clips in $source: an atlas needs tagged frames, a model '
        'animations.',
        source: 'animator',
      );
      return null;
    }
    final stem = source.split('/').last.split('.').first;
    final folder = '$root/$graphFolder';
    var name = stem;
    for (var i = 2; File('$folder/$name.animator.json').existsSync(); i++) {
      name = '${stem}_$i';
    }
    final session = AnimatorGraphSession(
      jge.AnimatorGraph(atlasPath: source),
      root: root,
    );
    try {
      session.addStatesForClips(read.names);
      final path = await session.save(
        to: '$graphFolder/$name.${AnimatorGraphSession.extension}',
      );
      scope.openWorkspace(workspaceId, path: path);
      return path;
    } on FileSystemException catch (e) {
      scope.log.log('Could not save the animator: ${e.message}');
      return null;
    } finally {
      session.dispose();
    }
  }

  @override
  List<ComponentEditorExtras> get componentExtras => [
    ComponentEditorExtras(
      type: 'AnimatorComponent',
      actions: [
        InspectorAction(
          id: 'animator_editor.open',
          label: 'Edit in Animator',
          icon: Icons.account_tree_outlined,
          run: (context, component) async {
            final scope = EditorScopeProvider.of(context);
            final path = (component as jge.AnimatorComponent).graphPath.trim();
            if (path.isEmpty) {
              scope.openWorkspace(workspaceId, path: '$graphFolder/');
            } else if (jge.AnimatorOverrideSet.isOverrideSet(path)) {
              scope.openWorkspace(overrideWorkspaceId, path: path);
            } else {
              scope.openWorkspace(workspaceId, path: path);
            }
          },
        ),
      ],
      summary: summaryOf,
    ),
  ];

  /// One line on an animator: its graph's name, and the state it is in.
  static String summaryOf(jge.Component component) {
    final a = component as jge.AnimatorComponent;
    final path = a.graphPath.trim();
    if (path.isEmpty) return 'no graph';
    final name = path.split('/').last.split('.').first;
    return a.currentState.isEmpty ? name : '$name · ${a.currentState}';
  }

  @override
  List<SceneValidator> get validators => [unboundParameters];

  /// The scene's animators' parameters bound to a source the engine has no
  /// reader for — which leaves them at their defaults — and override sets
  /// borrowing a graph that is not there.
  static List<SceneProblem> unboundParameters(ValidationContext context) {
    final out = <SceneProblem>[];
    final bindings = context.world.context.animatorBindings;
    for (final entity in context.world.entities) {
      final animator = entity.getComponent<jge.AnimatorComponent>();
      final path = animator?.graphPath.trim() ?? '';
      if (path.isEmpty) continue;
      final who = entity.name ?? 'An entity';
      var graphPath = path;
      if (jge.AnimatorOverrideSet.isOverrideSet(path)) {
        final setJson = context.readJson(path);
        if (setJson == null) continue; // the host says it is missing
        try {
          graphPath = jge.AnimatorOverrideSet.fromJson(setJson).graphPath;
        } on FormatException {
          continue;
        }
        if (graphPath.isEmpty || !context.fileExists(graphPath)) {
          out.add(
            SceneProblem(
              severity: ProblemSeverity.error,
              entity: entity,
              message:
                  '$who: the override set $path borrows '
                  '${graphPath.isEmpty ? 'no graph' : graphPath}, which is '
                  'not there.',
              hint: 'Open the set and name the .animator.json it runs.',
            ),
          );
          continue;
        }
      }
      final json = context.readJson(graphPath);
      if (json == null) continue;
      final jge.AnimatorGraph graph;
      try {
        graph = jge.AnimatorGraph.fromJson(json);
      } on FormatException {
        continue;
      }
      final unknown = [
        for (final p in graph.parameters)
          if (p.binding != null && bindings.of(p.binding!) == null)
            '"${p.name}" to "${p.binding}"',
      ];
      if (unknown.isEmpty) continue;
      out.add(
        SceneProblem(
          entity: entity,
          message:
              '$who: the animator binds ${unknown.join(', ')}, which nothing '
              'reads, so they stay at their defaults.',
          hint:
              'Register the source in code (context.animatorBindings'
              '.register), or pick another in the Animator\'s Parameters '
              'tab.',
        ),
      );
    }
    return out;
  }
}

extension<T> on T {
  T also(void Function(T it) f) {
    f(this);
    return this;
  }
}
