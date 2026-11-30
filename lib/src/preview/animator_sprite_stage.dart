import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:just_editor_core/just_editor_core.dart'
    show EditorTheme, PackageAssetPaths, PreviewGrid2D, PreviewLoader;
import 'package:just_game_engine/just_game_engine.dart';
import 'package:meta/meta.dart' show internal;

import '../session/session.dart';
import 'animator_simulation.dart';

/// The simulated graph played on its atlas: the frame a sprite would show
/// now — the topmost layer that plays something and is half shown or
/// more, its heaviest clip, at that layer's own clock.
@internal
class AnimatorSpriteStage extends StatefulWidget {
  const AnimatorSpriteStage({
    super.key,
    required this.session,
    required this.simulation,
  });

  /// Whose atlas.
  final AnimatorGraphSession session;

  /// What plays.
  final AnimatorSimulation simulation;

  @override
  State<AnimatorSpriteStage> createState() => _AnimatorSpriteStageState();
}

class _AnimatorSpriteStageState extends State<AnimatorSpriteStage> {
  SpriteAtlas? _atlas;
  String? _loaded;
  String? _problem;

  @override
  void initState() {
    super.initState();
    widget.simulation.addListener(_onTick);
  }

  @override
  void dispose() {
    widget.simulation.removeListener(_onTick);
    super.dispose();
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  Future<void> _load(String path) async {
    _loaded = path;
    _atlas = null;
    _problem = null;
    try {
      final files = PackageAssetPaths.of(widget.session.root);
      final json =
          jsonDecode(await files.file(path).readAsString())
              as Map<String, dynamic>;
      final slash = path.lastIndexOf('/');
      final atlas = await SpriteAtlas.fromJson(
        json,
        basePath: slash < 0 ? '' : path.substring(0, slash + 1),
        jsonPath: path,
        loadImage: (image) async {
          final bytes = await File(files.absolute(image)).readAsBytes();
          final codec = await ui.instantiateImageCodec(bytes);
          return (await codec.getNextFrame()).image;
        },
      );
      if (mounted && _loaded == path) setState(() => _atlas = atlas);
    } catch (e) {
      if (mounted && _loaded == path) {
        setState(() => _problem = 'Could not read $path: $e');
      }
    }
  }

  /// The layer a sprite shows of [out], as `SpriteAnimationTarget` picks
  /// it; null when none plays anything.
  static AnimatorLayerOutput? _shown(AnimatorOutput out) {
    for (var i = out.layers.length - 1; i >= 1; i--) {
      final l = out.layers[i];
      if (!l.isEmpty && l.weight >= SpriteAnimationTarget.showAt) return l;
    }
    return out.base.isEmpty ? null : out.base;
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.session.graph.value.atlasPath.trim();
    if (path.isEmpty) {
      return const _Note('Name an atlas in "Clips from" to see it play.');
    }
    if (path != _loaded) _load(path);
    final atlas = _atlas;
    if (_problem != null) return _Note(_problem!);
    if (atlas == null) return const PreviewLoader(label: 'Reading the atlas…');
    final out = widget.simulation.output;
    final layer = out == null ? null : _shown(out);
    final leaf = layer?.heaviest;
    if (layer == null || leaf == null) {
      return const _Note('Nothing plays: the layers are empty.');
    }
    final clip = atlas.getClip(leaf.clip);
    if (clip == null || clip.frames.isEmpty) {
      return _Note('The atlas has no clip "${leaf.clip}".');
    }
    // Where in the clip the layer's clock is.
    final total = clip.totalDuration;
    final pass = layer.loop
        ? layer.progress - layer.progress.floorToDouble()
        : layer.progress.clamp(0.0, 1.0);
    var at = pass * total;
    var frame = clip.frames.last;
    for (final f in clip.frames) {
      if (at < f.duration) {
        frame = f;
        break;
      }
      at -= f.duration;
    }
    final region = atlas.getRegion(frame.regionName);
    final image = region == null || region.pageIndex >= atlas.pages.length
        ? null
        : atlas.pages[region.pageIndex].image;
    if (region == null || image == null) {
      return _Note('Frame "${frame.regionName}" is not in the atlas.');
    }
    return CustomPaint(
      painter: _FramePainter(image, region.frame),
      child: Align(
        alignment: Alignment.bottomLeft,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Text(
            '${layer.name}: ${layer.path} · ${leaf.clip} · '
            'frame ${clip.frames.indexOf(frame) + 1}/${clip.frames.length}',
            style: TextStyle(fontSize: 10, color: EditorTheme.textMuted),
          ),
        ),
      ),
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

/// A frame of an atlas, fitted to the stage, pixels kept square, standing
/// on the ground line over the preview grid (a cell a power of two of the
/// sprite's pixels, at least 16 on screen).
final class _FramePainter extends CustomPainter {
  _FramePainter(this.image, this.frame);

  final ui.Image image;
  final Rect frame;

  @override
  void paint(Canvas canvas, Size size) {
    if (frame.isEmpty) return;
    final fit = (size.shortestSide * 0.8) / frame.longestSide;
    final scale = fit >= 1 ? fit.floorToDouble() : fit;
    final w = frame.width * scale, h = frame.height * scale;
    final dst = Rect.fromLTWH(
      (size.width - w) / 2,
      (size.height - h) / 2,
      w,
      h,
    );
    var pixels = 1.0;
    while (pixels * scale < 16) {
      pixels *= 2;
    }
    PreviewGrid2D.paint(
      canvas,
      Offset.zero & size,
      origin: Offset(size.width / 2, dst.bottom),
      cell: pixels * scale,
      groundY: dst.bottom,
    );
    canvas.drawImageRect(
      image,
      frame,
      dst,
      Paint()..filterQuality = FilterQuality.none,
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) =>
      !identical(old.image, image) || old.frame != frame;
}
