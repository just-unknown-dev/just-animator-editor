import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:just_editor_core/just_editor_core.dart'
    show
        EditorTheme,
        OrbitFlyEditorView,
        PackageAssetPaths,
        PreviewGrid3D,
        PreviewLoader,
        PreviewLook;
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_graphics_engine/just_graphics_engine.dart'
    show PosedModel, gltfToEngine;
import 'package:meta/meta.dart' show internal;

import '../session/session.dart';
import 'animator_simulation.dart';

/// The simulated graph played on its 3-D model, as the game plays it: the
/// engine's own skeletal target applies each step's output to a player,
/// the animation system's clock moves it on, and its sampler poses the
/// model — every layer, mask and crossfade as in the game. A graph with
/// root motion walks the model by its clips' travel, a trail behind it,
/// back to the start after a few metres. The editor's own orbit view looks
/// at it: drag to turn round it, the right or middle button to slide, the
/// wheel to come closer.
@internal
class AnimatorModelStage extends StatefulWidget {
  const AnimatorModelStage({
    super.key,
    required this.session,
    required this.simulation,
    this.renderer,
  });

  /// Whose model.
  final AnimatorGraphSession session;

  /// What plays.
  final AnimatorSimulation simulation;

  /// What draws it; the previews' shared renderer when null. A test passes
  /// one on a device that only records.
  final Renderer3D? renderer;

  @override
  State<AnimatorModelStage> createState() => _AnimatorModelStageState();
}

class _AnimatorModelStageState extends State<AnimatorModelStage>
    with SingleTickerProviderStateMixin {
  static Future<Renderer3D?>? _renderer;
  static String? _unsupported;

  Renderer3D? _gpu;
  String? _loaded;
  String? _problem;

  /// Whether the model [_loaded] names is still being read: a loader
  /// covers the view meanwhile.
  bool _loading = false;

  /// The ground the model stands on, as it opened: its height (the
  /// engine's +Y is down: the box's lowest point), the grid's spacing and
  /// where under the model it is centred. Null before a model has opened.
  ({double ground, double step, double x, double z})? _grid;
  GpuModel? _model;
  PosedModel? _posed;
  PlayerScratch? _scratch;
  Render3DScene _scene = _backed(Render3DScene());
  final Render3DView _camera = Render3DView();
  final AnimationPlayerComponent _player = AnimationPlayerComponent(
    crossfade: 0,
  );
  final OrbitFlyEditorView _orbit =
      OrbitFlyEditorView.of(OutputCamera(viewportSize: const Size(400, 400)))
        ..fieldOfView = math.pi / 4
        ..yaw = 0.6
        ..pitch = -0.2
        ..distance = 4;

  /// How far root motion has walked the model, in the engine's axes.
  final Vector3 _travel = Vector3.zero();

  /// Where it has been, newest last; null where it went back to the start.
  final List<Vector3?> _trail = [];

  /// Bumped as each frame is drawn: the trail is drawn again with it.
  final ValueNotifier<int> _drawn = ValueNotifier(0);

  /// How far it walks before it goes back to the start.
  static const double walkFor = 6;

  /// Poses the model once a frame, before anything paints ([_frame]).
  late final Ticker _ticker = createTicker((_) => _frame());

  @override
  void initState() {
    super.initState();
    widget.simulation.addStepListener(_onStep);
    final given = widget.renderer;
    if (given != null) {
      _gpu = given;
      return;
    }
    (_renderer ??= Renderer3D.tryCreate(
      onUnsupported: (r) => _unsupported = r,
    )).then((r) {
      if (mounted) setState(() => _gpu = r);
    });
  }

  @override
  void dispose() {
    widget.simulation.removeStepListener(_onStep);
    _ticker.dispose();
    _drawn.dispose();
    super.dispose();
  }

  /// [scene] over the backdrop every preview window has, with no sky.
  static Render3DScene _backed(Render3DScene scene) {
    final env = scene.environment;
    env
      ..sky = false
      ..clearColor = PreviewLook.sceneClearLinear(exposure: env.exposure);
    return scene;
  }

  /// Takes the step's root travel into [_travel] and the trail.
  void _takeTravel() {
    final p = _player;
    if (p.rootMotionBone == null) {
      if (_trail.isNotEmpty) {
        _travel.setZero();
        _trail.clear();
      }
      return;
    }
    if (p.rootDeltaSeconds <= 0) return;
    final d = p.rootDelta;
    // The model's axes (glTF) are the engine's with Y and Z turned round.
    _travel.add(Vector3(d.x, -d.y, -d.z));
    d.setZero();
    p.rootDeltaSeconds = 0;
    if (_travel.length > walkFor) {
      _travel.setZero();
      _trail.add(null);
    }
    _trail.add(Vector3.copy(_travel));
    if (_trail.length > 360) _trail.removeAt(0);
  }

  void _onStep(AnimatorOutput out, double dt) {
    final model = _model;
    if (model == null) return;
    SkeletalAnimationTarget.applyTo(_player, out, rootMotion: true);
    Animation3DSystem.advancePlayer(_player, model, dt);
    _takeTravel();
  }

  Future<void> _load(String path) async {
    _loaded = path;
    _problem = null;
    final gpu = _gpu;
    _loading = gpu != null;
    if (gpu == null) return;
    try {
      final file = PackageAssetPaths.of(widget.session.root).absolute(path);
      final data = await loadModelData(
        await File(file).readAsBytes(),
        name: path,
      );
      final model = await gpu.uploader.upload(data);
      // Clips the graph names from the project's other models, found as
      // the game finds them.
      final root = widget.session.root;
      Future<Uint8List?> readIfThere(String p) async {
        final f = File(PackageAssetPaths.of(root).absolute(p));
        return await f.exists() ? f.readAsBytes() : null;
      }

      ClipSources3D(
        (p) => File(PackageAssetPaths.of(root).absolute(p)).readAsBytes(),
        Skeletons3D(readIfThere),
      ).attach(model, path);
      final posed = PosedModel(model);
      if (!mounted || _loaded != path) return;
      // Added at the origin, as the engine adds models: `place` turns
      // glTF's axes into the engine's. (Given them here too, they were
      // turned twice, and the box framed lay under the ground.)
      _scene = _backed(Render3DScene())
        ..addModel(model, Matrix4.identity(), posed: posed);
      posed
        ..update()
        ..place(Matrix4.identity()..multiply(gltfToEngine));
      // Framed whole, as it stands before it plays.
      final instances = _scene.instances;
      ({double ground, double step, double x, double z})? grid;
      if (instances.isNotEmpty) {
        final box = Aabb3();
        for (final i in instances) {
          box.addBox(i.bounds);
        }
        _orbit.focusOn(box);
        final across = math.max(
          box.max.y - box.min.y,
          math.max(box.max.x - box.min.x, box.max.z - box.min.z),
        );
        grid = (
          ground: box.max.y,
          step: PreviewGrid3D.stepFor(across),
          x: (box.min.x + box.max.x) / 2,
          z: (box.min.z + box.max.z) / 2,
        );
      }
      setState(() {
        _loading = false;
        _grid = grid;
        _model = model;
        _posed = posed;
        _scratch = PlayerScratch(model.data.nodes.length);
      });
      if (!_ticker.isActive) _ticker.start();
    } catch (e) {
      if (mounted && _loaded == path) {
        setState(() {
          _loading = false;
          _problem = 'Could not load $path: $e';
        });
      }
    }
  }

  /// Poses the model, places the camera and has the trail drawn again.
  /// [_ticker] calls it before the frame paints: the 3-D view's own frame
  /// callback ([_sized]) runs while it paints, when asking anything to
  /// paint again is an error.
  void _frame() {
    final model = _model, posed = _posed, scratch = _scratch;
    if (model != null && posed != null && scratch != null) {
      samplePlayer(_player, model, posed.pose, scratch);
      posed
        ..update()
        ..place(
          Matrix4.translationValues(_travel.x, _travel.y, _travel.z)
            ..multiply(gltfToEngine),
        );
    }
    _camera.lookAt(_orbit.eye, _orbit.pivot);
    _drawn.value++;
  }

  /// Keeps the orbit's size the view's. Called as the view paints, so it
  /// sets plain fields only.
  void _sized(Duration elapsed, Size size) {
    if (size != _orbit.viewportSize && !size.isEmpty) {
      _orbit.viewportSize = size;
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.session.graph.value.atlasPath.trim();
    final gpu = _gpu;
    if (gpu == null) {
      return _unsupported == null
          ? const PreviewLoader(label: 'Starting the 3-D view…')
          : _note('The 3-D preview needs Flutter GPU: $_unsupported');
    }
    if (path != _loaded) _load(path);
    if (_problem != null) return _note(_problem!);
    return Listener(
      onPointerMove: (e) {
        if (e.buttons == kPrimaryButton) {
          _orbit.orbit(e.delta);
        } else if (e.buttons & (kSecondaryButton | kMiddleMouseButton) != 0) {
          _orbit.pan(e.delta);
        }
      },
      onPointerSignal: (e) {
        if (e is PointerScrollEvent) _orbit.dolly(-e.scrollDelta.dy * 0.0015);
      },
      child: Stack(
        children: [
          Positioned.fill(
            child: Scene3DView(
              renderer: gpu,
              scene: _scene,
              camera: _camera,
              fieldOfView: _orbit.fieldOfView,
              onFrame: _sized,
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              // Drawn again every frame on its own, not with the window.
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _TrailPainter(
                    _trail,
                    _camera,
                    grid: _grid,
                    repaint: _drawn,
                  ),
                ),
              ),
            ),
          ),
          if (_loading)
            const Positioned.fill(
              child: ColoredBox(
                color: PreviewLook.backdrop,
                child: PreviewLoader(label: 'Loading the model…'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _note(String text) => Center(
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

/// The ground under the model, as every 3-D preview draws it, and root
/// motion's trail, drawn over the 3-D view through its camera: where the
/// model has walked, and a cross where it started.
final class _TrailPainter extends CustomPainter {
  _TrailPainter(
    this.trail,
    this.camera, {
    this.grid,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final List<Vector3?> trail;
  final Render3DView camera;

  /// The ground's grid; none before a model has opened.
  final ({double ground, double step, double x, double z})? grid;

  static Offset? _project(Matrix4 m, Size size, double x, double y, double z) =>
      PreviewGrid3D.project(m, size, x, y, z);

  @override
  void paint(Canvas canvas, Size size) {
    final m = camera.projection.multiplied(camera.view);
    if (grid case final g?) {
      PreviewGrid3D.paint(
        canvas,
        size,
        m,
        groundY: g.ground,
        step: g.step,
        centreX: g.x,
        centreZ: g.z,
      );
    }
    if (trail.isEmpty) return;
    final line = Paint()
      ..color = const Color(0xCC7DE6B1)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    Offset? last;
    for (final p in trail) {
      final at = p == null ? null : _project(m, size, p.x, p.y, p.z);
      if (at != null && last != null) canvas.drawLine(last, at, line);
      last = at;
    }
    final start = _project(m, size, 0, 0, 0);
    if (start != null) {
      final cross = Paint()
        ..color = const Color(0x99FFFFFF)
        ..strokeWidth = 1;
      canvas
        ..drawLine(
          start - const Offset(6, 0),
          start + const Offset(6, 0),
          cross,
        )
        ..drawLine(
          start - const Offset(0, 6),
          start + const Offset(0, 6),
          cross,
        );
    }
  }

  @override
  bool shouldRepaint(_TrailPainter old) => true;
}
