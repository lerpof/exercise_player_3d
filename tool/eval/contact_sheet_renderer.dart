import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/paint_solver.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/canvas_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:exercise_player_3d/src/rendering/scene_assembler.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import 'occlusion_validator.dart';

/// Layer 2 headless Flutter [Canvas] renderer that composites labeled keyframe
/// tiles into a PNG contact sheet for visual or multimodal-agent inspection.
class ContactSheetRenderer {
  /// Creates a [ContactSheetRenderer] with configurable tile dimensions and
  /// visual styling.
  const ContactSheetRenderer({
    this.tileWidth = defaultTileWidth,
    this.tileHeight = defaultTileHeight,
    this.captionHeight = defaultCaptionHeight,
    this.theme = ExerciseTheme.softBlue,
    this.accent = const Color(0xFFFF5A4E),
  })  : assert(tileWidth > 0, 'tileWidth must be positive'),
        assert(
          tileHeight > captionHeight,
          'tileHeight must exceed captionHeight',
        ),
        assert(captionHeight >= 0, 'captionHeight must be non-negative');

  /// Default pixel width of a single keyframe tile.
  static const int defaultTileWidth = 400;

  /// Default pixel height of a single keyframe tile (including caption bar).
  static const int defaultTileHeight = 400;

  /// Default pixel height of the per-tile caption bar.
  static const int defaultCaptionHeight = 32;

  /// Number of tile columns in every generated contact sheet (`2`).
  static const int columns = 2;

  /// Standard cycle progress percentages rendered in the default 2x2 grid.
  static const List<double> defaultFractions = <double>[0, 0.25, 0.50, 0.75];

  static const Color _sheetBackground = Color(0xFF141820);
  static const Color _captionBackground = Color(0xFF1E2430);
  static const Color _anomalyBorderColor = Color(0xFFFF453A);
  static const Color _anomalyBadgeColor = Color(0xFFD92D20);
  static const String _fontFamilyName = 'EvalSans';
  static Future<String?>? _loadedFontFamilyFuture;
  static String? _loadedFontFamily;

  /// Width of each keyframe tile in pixels.
  final int tileWidth;

  /// Height of each keyframe tile in pixels (including [captionHeight]).
  final int tileHeight;

  /// Height of the top caption bar inside each tile in pixels.
  final int captionHeight;

  /// Backdrop and lighting theme used for each rendered 3D scene tile.
  final ExerciseTheme theme;

  /// Accent color used for active muscle highlights and mistake spots.
  final Color accent;

  /// Returns the expected contact-sheet pixel dimensions for whether a
  /// dedicated anomaly [hasHighlightFrame] tile is included.
  ({int width, int height}) sheetDimensions({
    required bool hasHighlightFrame,
  }) =>
      (
        width: columns * tileWidth,
        height: (hasHighlightFrame ? 3 : 2) * tileHeight,
      );

  /// Renders a PNG contact sheet for [exerciseId] ([sex]) in [mode] from
  /// [assets] and returns the encoded PNG bytes.
  ///
  /// Renders keyframes at `0%`, `25%`, `50%`, and `75%` of `skin.frames` in a
  /// 2x2 grid. When [highlightFrame] is provided, expands to a 2x3 grid with an
  /// anomaly-badged tile at [highlightFrame] (optionally orbited to
  /// [highlightViewpoint] and tinted with [occlusionOverlay]) and an optional
  /// [anomalySummary].
  Future<Uint8List> render({
    required ExerciseSceneAssets assets,
    required String exerciseId,
    required ExerciseSex sex,
    String mode = 'good',
    Exercise? exercise,
    int? highlightFrame,
    OcclusionViewpoint? highlightViewpoint,
    OcclusionFrameResult? occlusionOverlay,
    String? anomalySummary,
    bool highlightMuscles = true,
  }) async {
    final skin = SkinningEngine(clip: assets.clip, rig: assets.rig);
    if (skin.frames <= 0) {
      throw StateError(
        'Cannot render contact sheet for "$exerciseId" (${sex.key}): clip has 0 frames',
      );
    }

    await _ensureFontLoaded();

    final assembler = SceneAssembler(assets: assets, skin: skin);
    final camera = OrbitCamera();
    final headerCamera = assets.clip.header.camera;
    final bounds = assets.clip.header.bounds;
    OcclusionViewpoint.defaultView.applyToCamera(
      camera,
      framing: headerCamera,
      bounds: bounds,
    );
    OrbitCamera? anomalyCamera;
    if (highlightFrame != null &&
        highlightViewpoint != null &&
        highlightViewpoint != OcclusionViewpoint.defaultView) {
      anomalyCamera = OrbitCamera();
      highlightViewpoint.applyToCamera(
        anomalyCamera,
        framing: headerCamera,
        bounds: bounds,
      );
    }

    final totalFrames = skin.frames;
    final tiles = <_TileSpec>[
      for (final fraction in defaultFractions)
        _TileSpec(
          frame: (totalFrames * fraction).floor().clamp(0, totalFrames - 1),
          isAnomaly: false,
        ),
      if (highlightFrame != null)
        _TileSpec(
          frame: highlightFrame.clamp(0, totalFrames - 1),
          isAnomaly: true,
        ),
    ];

    final hasHighlight = highlightFrame != null;
    final dims = sheetDimensions(hasHighlightFrame: hasHighlight);
    final renderer = CanvasExerciseRenderer();
    ui.Image? skinImage;
    ui.Image? overlayImage;

    try {
      skinImage = await _decodeSkinImage(assets.skinBytes);
      overlayImage =
          hasHighlight ? await _decodeMaskOverlay(occlusionOverlay) : null;
      final weights = <String, double>{mode: 1.0};
      final mistake = _findMistake(exercise, mode);
      final guideRadius = assets.clip.header.guides[mode]?.radius;
      VertexRing? vertexRing;

      final recorder = ui.PictureRecorder();
      var recorded = false;
      final ui.Picture picture;
      try {
        final canvas = Canvas(
          recorder,
          Rect.fromLTWH(0, 0, dims.width.toDouble(), dims.height.toDouble()),
        )..drawRect(
            Rect.fromLTWH(0, 0, dims.width.toDouble(), dims.height.toDouble()),
            Paint()..color = _sheetBackground,
          );

        for (var i = 0; i < tiles.length; i++) {
          final tile = tiles[i];
          final col = i % columns;
          final row = i ~/ columns;
          final dx = col * tileWidth.toDouble();
          final dy = row * tileHeight.toDouble();

          skin.pose(tile.frame, weights: weights);
          assembler.updateTransforms(skin);

          final (:paintWeights, :isMistakeHighlight) = _resolvePaint(
            skin: skin,
            mode: mode,
            exercise: exercise,
            mistake: mistake,
            guideRadius: guideRadius,
            highlightMuscles: highlightMuscles,
            getRing: () => vertexRing ??= VertexRing(skin),
          );

          final tileCamera = (tile.isAnomaly && anomalyCamera != null)
              ? anomalyCamera
              : camera;

          _drawTile(
            canvas: canvas,
            dx: dx,
            dy: dy,
            tile: tile,
            totalFrames: totalFrames,
            exerciseId: exerciseId,
            sex: sex,
            mode: mode,
            renderer: renderer,
            scene: RenderSceneData(
              skin: skin,
              camera: tileCamera,
              equipment: assembler.instances,
              paintWeights: paintWeights,
              theme: theme,
              accent: accent,
              isMistakeHighlight: isMistakeHighlight,
              skinImage: skinImage,
            ),
            highlightViewpoint: tile.isAnomaly ? highlightViewpoint : null,
            overlayImage: tile.isAnomaly ? overlayImage : null,
          );
        }

        if (hasHighlight) {
          _drawAnomalyPanel(
            canvas: canvas,
            dx: tileWidth.toDouble(),
            dy: 2 * tileHeight.toDouble(),
            exerciseId: exerciseId,
            sex: sex,
            mode: mode,
            highlightFrame: highlightFrame.clamp(0, totalFrames - 1),
            totalFrames: totalFrames,
            anomalySummary: anomalySummary,
          );
        }

        picture = recorder.endRecording();
        recorded = true;
      } finally {
        if (!recorded) {
          recorder.endRecording().dispose();
        }
      }
      final ui.Image image;
      try {
        image = await picture.toImage(dims.width, dims.height);
      } finally {
        picture.dispose();
      }

      try {
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData == null) {
          throw StateError('Failed to encode contact sheet PNG bytes');
        }
        return byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        );
      } finally {
        image.dispose();
      }
    } finally {
      overlayImage?.dispose();
      skinImage?.dispose();
      renderer.dispose();
    }
  }

  void _drawTile({
    required Canvas canvas,
    required double dx,
    required double dy,
    required _TileSpec tile,
    required int totalFrames,
    required String exerciseId,
    required ExerciseSex sex,
    required String mode,
    required CanvasExerciseRenderer renderer,
    required RenderSceneData scene,
    OcclusionViewpoint? highlightViewpoint,
    ui.Image? overlayImage,
  }) {
    final w = tileWidth.toDouble();
    final h = tileHeight.toDouble();
    final capH = captionHeight.toDouble();
    final sceneSize = Size(w, math.max(1, h - capH));

    canvas
      ..save()
      ..translate(dx, dy)
      ..clipRect(Rect.fromLTWH(0, 0, w, h));

    if (capH > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, w, capH),
        Paint()
          ..color = tile.isAnomaly ? _anomalyBadgeColor : _captionBackground,
      );
      final pct =
          totalFrames <= 1 ? 0 : (tile.frame * 100 / (totalFrames - 1)).round();
      final prefix = !tile.isAnomaly
          ? ''
          : (highlightViewpoint != null
              ? '[ANOMALY ${highlightViewpoint.label}] '
              : '[ANOMALY] ');
      final caption =
          '$prefix$exerciseId (${sex.key}) — $mode | frame ${tile.frame}/$totalFrames ($pct%)';
      _drawText(
        canvas: canvas,
        text: caption,
        offset: Offset(8, math.max(2, (capH - 15) * 0.5)),
        maxWidth: math.max(1, w - 16),
        fontSize: 11,
        fontWeight: tile.isAnomaly ? FontWeight.w700 : FontWeight.w500,
        ellipsis: '…',
      );
    }

    canvas
      ..save()
      ..translate(0, capH)
      ..clipRect(Offset.zero & sceneSize);
    renderer.render(canvas, sceneSize, scene);
    if (tile.isAnomaly && overlayImage != null) {
      canvas.drawImageRect(
        overlayImage,
        Rect.fromLTWH(
          0,
          0,
          overlayImage.width.toDouble(),
          overlayImage.height.toDouble(),
        ),
        Offset.zero & sceneSize,
        Paint()
          ..filterQuality = ui.FilterQuality.none
          ..color = const Color.fromARGB(115, 255, 255, 255),
      );
    }
    canvas.restore();

    if (tile.isAnomaly) {
      canvas.drawRect(
        Rect.fromLTWH(1.5, 1.5, w - 3, h - 3),
        Paint()
          ..color = _anomalyBorderColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }

    canvas.restore();
  }

  void _drawAnomalyPanel({
    required Canvas canvas,
    required double dx,
    required double dy,
    required String exerciseId,
    required ExerciseSex sex,
    required String mode,
    required int highlightFrame,
    required int totalFrames,
    String? anomalySummary,
  }) {
    final w = tileWidth.toDouble();
    final h = tileHeight.toDouble();
    final body = anomalySummary != null && anomalySummary.isNotEmpty
        ? anomalySummary
        : 'Worst anomaly flagged at frame $highlightFrame/$totalFrames.';

    canvas
      ..save()
      ..translate(dx, dy)
      ..clipRect(Rect.fromLTWH(0, 0, w, h))
      ..drawRect(
        Rect.fromLTWH(0, 0, w, h),
        Paint()..color = const Color(0xFF1A1D26),
      );

    _drawText(
      canvas: canvas,
      text: 'ANOMALY SUMMARY\n$exerciseId (${sex.key}) — $mode\n\n$body',
      offset: const Offset(16, 16),
      maxWidth: math.max(1, w - 32),
      fontSize: 13,
      color: const Color(0xFFF2F4F8),
      maxLines: 12,
      ellipsis: '…',
    );

    canvas.restore();
  }

  static void _drawText({
    required Canvas canvas,
    required String text,
    required Offset offset,
    required double maxWidth,
    required double fontSize,
    FontWeight fontWeight = FontWeight.w500,
    Color color = const Color(0xFFF5F7FA),
    int maxLines = 1,
    String? ellipsis,
  }) {
    final builder = ui.ParagraphBuilder(
      ui.ParagraphStyle(
        fontFamily: _loadedFontFamily,
        fontSize: fontSize,
        fontWeight: fontWeight,
        maxLines: maxLines,
        ellipsis: ellipsis,
      ),
    )
      ..pushStyle(
        ui.TextStyle(
          color: color,
          fontFamily: _loadedFontFamily,
          fontSize: fontSize,
          fontWeight: fontWeight,
        ),
      )
      ..addText(text);
    final paragraph = builder.build()
      ..layout(ui.ParagraphConstraints(width: maxWidth));
    try {
      canvas.drawParagraph(paragraph, offset);
    } finally {
      paragraph.dispose();
    }
  }

  static Future<void> _ensureFontLoaded() async {
    _loadedFontFamily = await (_loadedFontFamilyFuture ??= _loadSystemFont());
  }

  static Future<String?> _loadSystemFont() async {
    for (final path in _candidateFontPaths()) {
      try {
        final file = File(path);
        if (!file.existsSync()) continue;
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) continue;
        await ui.loadFontFromList(bytes, fontFamily: _fontFamilyName);
        return _fontFamilyName;
      } on Object {
        // Fall through to the next candidate font if unavailable or invalid.
      }
    }
    return null;
  }

  static List<String> _candidateFontPaths() {
    const relativeRoboto =
        'bin/cache/artifacts/material_fonts/Roboto-Regular.ttf';
    final candidates = <String>[
      p.join(Directory.current.path, '.fvm', 'flutter_sdk', relativeRoboto),
      if (Platform.environment['FLUTTER_ROOT'] case final root?
          when root.isNotEmpty)
        p.join(root, relativeRoboto),
    ];

    var dir = File(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 8; i++) {
      candidates.add(p.join(dir.path, relativeRoboto));
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }

    candidates.addAll(const <String>[
      '/System/Library/Fonts/Supplemental/Arial.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    ]);
    return candidates;
  }

  static Future<ui.Image?> _decodeMaskOverlay(
    OcclusionFrameResult? overlay,
  ) async {
    if (overlay == null || overlay.width <= 0 || overlay.height <= 0) {
      return null;
    }
    final pixelCount = overlay.width * overlay.height;
    if (overlay.mask.length < pixelCount) return null;

    var hasAny = false;
    final rgba = Uint8List(pixelCount * 4);
    for (var i = 0; i < pixelCount; i++) {
      if (overlay.mask[i] != OcclusionFrameResult.maskClean) {
        hasAny = true;
        final off = i * 4;
        rgba[off] = 255;
        rgba[off + 1] = 45;
        rgba[off + 2] = 32;
        rgba[off + 3] = 255;
      }
    }
    if (!hasAny) return null;

    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      overlay.width,
      overlay.height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  static Future<ui.Image?> _decodeSkinImage(Uint8List skinBytes) async {
    if (skinBytes.isEmpty) return null;
    try {
      final codec = await ui.instantiateImageCodec(skinBytes);
      try {
        final frameInfo = await codec.getNextFrame();
        return frameInfo.image;
      } finally {
        codec.dispose();
      }
    } on Object {
      // Allow rendering without skin texture if bytes are synthetic/unrecognized.
      return null;
    }
  }

  static ExerciseMistake? _findMistake(Exercise? exercise, String mode) {
    if (exercise == null || mode == 'good') return null;
    for (final mistake in exercise.mistakes) {
      if (mistake.id == mode) return mistake;
    }
    return null;
  }

  static ({Float32List paintWeights, bool isMistakeHighlight}) _resolvePaint({
    required SkinningEngine skin,
    required String mode,
    required Exercise? exercise,
    required ExerciseMistake? mistake,
    required double? guideRadius,
    required bool highlightMuscles,
    required VertexRing Function() getRing,
  }) {
    if (!highlightMuscles) {
      return (
        paintWeights: Float32List(skin.spans.length),
        isMistakeHighlight: false,
      );
    }

    if (mode != 'good' && mistake != null && guideRadius != null) {
      final spot = PaintSolver.paintSpot(
        skin,
        mistake.region,
        guideRadius,
        ring: getRing(),
      );
      if (spot != null) {
        return (paintWeights: spot, isMistakeHighlight: true);
      }
    }

    final muscleCount = (skin.clip.header.counts.length - 1).clamp(0, 64);
    final opacity = <double>[
      for (var i = 0; i < muscleCount; i++)
        if (exercise != null && i < exercise.muscles.length)
          exercise.muscles[i].share
        else
          1.0,
    ];
    return (
      paintWeights: PaintSolver.paintMuscles(
        skin,
        opacity,
      ),
      isMistakeHighlight: false,
    );
  }
}

class _TileSpec {
  const _TileSpec({required this.frame, required this.isAnomaly});

  final int frame;
  final bool isAnomaly;
}
