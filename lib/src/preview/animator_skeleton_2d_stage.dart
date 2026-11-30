import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:just_editor_core/just_editor_core.dart' show PackageAssetPaths;
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:meta/meta.dart' show internal;

import '../session/session.dart';
import 'animator_simulation.dart';

/// The graph played on a 2-D skeleton (`.skeleton2d.json` in "Clips
/// from"), as the game plays it: the engine's own bone player (states,
/// crossfades, blends, layers through their inline masks), the skeleton's
/// IK, its parts drawn by the engine's own render item — fitted to the
/// stage.
@internal
class AnimatorSkeleton2DStage extends StatefulWidget {
  /// A stage for [session]'s graph, played by [simulation].
  const AnimatorSkeleton2DStage({
    super.key,
    required this.session,
    required this.simulation,
  });

  /// Whose skeleton.
  final AnimatorGraphSession session;

  /// What plays.
  final AnimatorSimulation simulation;

  @override
  State<AnimatorSkeleton2DStage> createState() =>
      _AnimatorSkeleton2DStageState();
}

class _AnimatorSkeleton2DStageState extends State<AnimatorSkeleton2DStage> {
  final World _world = World()..initialize();
  final Skeleton2DComponent _component = Skeleton2DComponent();
  late final Entity _entity = _world.createEntityWithComponents([
    TransformComponent(),
    _component,
  ]);
  late final Skeleton2DRenderItem _item = Skeleton2DRenderItem(_component);
  String? _loaded;
  String? _problem;
  Skeleton2DInstance? _instance;
  BonePlayer2D? _player;
  double _lastTime = 0;
  Rect? _bounds;

  /// Where the skeleton stands (its space, +Y down): the lowest point of
  /// its bones in the setup pose, the root at least.
  double _ground = 0;

  @override
  void initState() {
    super.initState();
    widget.simulation
      ..addStepListener(_onStep)
      ..addListener(_onTick);
  }

  @override
  void dispose() {
    widget.simulation
      ..removeStepListener(_onStep)
      ..removeListener(_onTick);
    _world.dispose();
    super.dispose();
  }

  void _onTick() {
    // Started over: the player starts over too.
    if (widget.simulation.time < _lastTime) _player = null;
    _lastTime = widget.simulation.time;
    if (mounted) setState(() {});
  }

  void _onStep(AnimatorOutput output, double dt) {
    final instance = _instance;
    if (instance == null) return;
    final player = _player ??= BonePlayer2D(instance.data);
    player.apply(output, (mask) => boneMask2D(instance.data, mask, null));
    instance
      ..beginStep()
      ..elapsed += dt;
    player.step(dt, instance.pose);
    solveIk2D(instance.pose, instance.world);
    instance.endStep();
  }

  Future<void> _load(String path) async {
    _loaded = path;
    _instance = null;
    _player = null;
    _problem = null;
    try {
      final files = PackageAssetPaths.of(widget.session.root);
      final file = Skeleton2DFile.parse(await files.file(path).readAsString());
      final data = Skeleton2DData.of(file);
      SpriteAtlas? atlas;
      if (file.atlas.isNotEmpty) {
        final json =
            jsonDecode(await files.file(file.atlas).readAsString())
                as Map<String, dynamic>;
        final slash = file.atlas.lastIndexOf('/');
        atlas = await SpriteAtlas.fromJson(
          json,
          basePath: slash < 0 ? '' : file.atlas.substring(0, slash + 1),
          jsonPath: file.atlas,
          loadImage: (image) async {
            final bytes = await File(files.absolute(image)).readAsBytes();
            final codec = await ui.instantiateImageCodec(bytes);
            return (await codec.getNextFrame()).image;
          },
        );
      }
      if (!mounted || _loaded != path) return;
      final instance = Skeleton2DInstance(path, data, atlas);
      setState(() {
        _instance = instance;
        _component.instance = instance;
        _bounds = _boundsOf(instance);
        _ground = _groundOf(instance);
      });
    } catch (e) {
      if (mounted && _loaded == path) {
        setState(() => _problem = 'Could not read $path: $e');
      }
    }
  }

  /// The setup pose's bones' reach, to fit the stage to.
  static Rect _boundsOf(Skeleton2DInstance instance) {
    final w = instance.world;
    var rect = Rect.zero;
    for (var b = 0; b < instance.data.boneCount; b++) {
      final len = instance.data.file.bones[b].length;
      final o = Offset(w[b * 6 + 4], w[b * 6 + 5]);
      final tip = o + Offset(w[b * 6], w[b * 6 + 2]) * len;
      rect = rect.expandToInclude(Rect.fromPoints(o, tip));
    }
    // A margin: an eighth of the larger side, at least 16.
    return rect.inflate((rect.longestSide / 8).clamp(16.0, double.infinity));
  }

  /// The lowest point of the setup pose's bones, the root at least.
  static double _groundOf(Skeleton2DInstance instance) {
    final w = instance.world;
    var low = 0.0;
    for (var b = 0; b < instance.data.boneCount; b++) {
      final y = w[b * 6 + 5];
      final tip = y + w[b * 6 + 2] * instance.data.file.bones[b].length;
      low = math.max(low, math.max(y, tip));
    }
    return low;
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.session.graph.value.atlasPath.trim();
    if (path != _loaded) _load(path);
    if (_problem != null) return _Note(_problem!);
    final instance = _instance;
    if (instance == null) {
      return const PreviewLoader(label: 'Reading the skeleton…');
    }
    if (instance.atlas == null) {
      return const _Note(
        'The skeleton names no atlas: its parts have no '
        'pictures to show.',
      );
    }
    return CustomPaint(
      painter: _SkeletonPainter(
        world: _world,
        entity: _entity,
        item: _item,
        bounds: _bounds ?? Rect.zero,
        ground: _ground,
        version: widget.simulation.time,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 11, color: EditorTheme.textMuted),
      ),
    ),
  );
}

/// The skeleton drawn by the engine's render item, its setup reach fitted
/// to the stage.
final class _SkeletonPainter extends CustomPainter {
  _SkeletonPainter({
    required this.world,
    required this.entity,
    required this.item,
    required this.bounds,
    required this.ground,
    required this.version,
  });

  final World world;
  final Entity entity;
  final Skeleton2DRenderItem item;
  final Rect bounds;

  /// Where the skeleton stands, in its space: the ground line.
  final double ground;
  final double version;

  @override
  void paint(Canvas canvas, Size size) {
    if (bounds.isEmpty || size.isEmpty) return;
    final fit =
        (size.width / bounds.width < size.height / bounds.height
            ? size.width / bounds.width
            : size.height / bounds.height) *
        0.9;
    // The skeleton's root on the stage: a bright grid line crosses there,
    // a cell every 16 of its units, and the ground line under it.
    final root = Offset(
      size.width / 2 - bounds.center.dx * fit,
      size.height / 2 - bounds.center.dy * fit,
    );
    PreviewGrid2D.paint(
      canvas,
      Offset.zero & size,
      origin: root,
      cell: 16 * fit,
      groundY: root.dy + ground * fit,
    );
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(fit)
      ..translate(-bounds.center.dx, -bounds.center.dy);
    item.render(canvas, RenderContext(world: world, size: size), entity);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SkeletonPainter old) => true;
}
