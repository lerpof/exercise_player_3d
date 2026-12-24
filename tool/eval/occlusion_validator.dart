import 'dart:math' as math;
import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/canvas_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:exercise_player_3d/src/rendering/scene_assembler.dart';
import 'package:flutter/painting.dart';
import 'package:vector_math/vector_math_64.dart';

import 'animation_validator.dart';

/// Camera orbit preset evaluated by [OcclusionValidator].
enum OcclusionViewpoint {
  /// Default overview camera framing from `ClipHeader.camera`.
  defaultView('default'),

  /// Front-facing view (`yaw = 0°`), preserving default pitch and framing.
  front('front'),

  /// Camera orbited `+90°` in yaw relative to [defaultView].
  orbitPlus90('orbit+90'),

  /// Camera orbited `-90°` in yaw relative to [defaultView].
  orbitMinus90('orbit-90');

  const OcclusionViewpoint(this.label);

  /// Stable label recorded on [AnimationAnomaly.viewpoint].
  final String label;

  /// Parses an [OcclusionViewpoint] from its [label], returning `null` when
  /// [value] does not match any preset.
  static OcclusionViewpoint? tryParse(String? value) {
    if (value == null) return null;
    for (final v in OcclusionViewpoint.values) {
      if (v.label == value) {
        return v;
      }
    }
    return null;
  }

  /// Configures [camera] for this viewpoint using [OrbitCamera.show] and
  /// [OrbitCamera.drag] so camera math matches live user orbit.
  void applyToCamera(
    OrbitCamera camera, {
    ClipFraming? framing,
    ClipBounds? bounds,
  }) {
    final effectiveFraming = framing ?? _fallbackFraming(bounds);
    camera.show(effectiveFraming, bounds);
    final defaultYaw =
        math.atan2(effectiveFraming.from.x, effectiveFraming.from.z);
    switch (this) {
      case OcclusionViewpoint.defaultView:
        break;
      case OcclusionViewpoint.front:
        if (defaultYaw != 0.0) {
          camera.drag(defaultYaw, 0);
        }
      case OcclusionViewpoint.orbitPlus90:
        camera.drag(-math.pi / 2, 0);
      case OcclusionViewpoint.orbitMinus90:
        camera.drag(math.pi / 2, 0);
    }
  }

  static ClipFraming _fallbackFraming(ClipBounds? bounds) {
    if (bounds == null) {
      return ClipFraming(
        center: Vector3.zero(),
        from: Vector3(0, 0, 1),
        height: 2,
        width: 2,
      );
    }
    final center = (bounds.min + bounds.max) * 0.5;
    final dx = bounds.max.x - bounds.min.x;
    final dy = bounds.max.y - bounds.min.y;
    final dz = bounds.max.z - bounds.min.z;
    return ClipFraming(
      center: center,
      from: Vector3(0, 0, 1),
      height: math.max(0.5, dy + 0.3),
      width: math.max(0.5, math.max(dx, dz) + 0.3),
    );
  }
}

/// Per-pixel Z-buffer vs. painter-order comparison result for a single posed
/// frame and [OcclusionViewpoint].
class OcclusionFrameResult {
  /// Creates an [OcclusionFrameResult].
  const OcclusionFrameResult({
    required this.width,
    required this.height,
    required this.viewpoint,
    required this.coveredPixels,
    required this.bodyEquipmentWrongPixels,
    required this.equipmentSelfWrongPixels,
    required this.maxBodyEquipmentDepthError,
    required this.maxEquipmentSelfDepthError,
    required this.mask,
  });

  /// Mask code indicating no mis-occlusion at a pixel.
  static const int maskClean = 0;

  /// Mask code indicating body/equipment depth bleed at a pixel.
  static const int maskBodyEquipment = 1;

  /// Mask code indicating equipment self-occlusion at a pixel.
  static const int maskEquipmentSelf = 2;

  /// Raster width in pixels.
  final int width;

  /// Raster height in pixels.
  final int height;

  /// Camera viewpoint used to rasterize this frame.
  final OcclusionViewpoint viewpoint;

  /// Total pixels covered by at least one front-facing triangle.
  final int coveredPixels;

  /// Covered pixels where body and equipment painted in the wrong depth order.
  final int bodyEquipmentWrongPixels;

  /// Covered pixels where equipment painted over closer equipment.
  final int equipmentSelfWrongPixels;

  /// Largest `painterZ - minZ` discrepancy in metres for body/equipment bleed.
  final double maxBodyEquipmentDepthError;

  /// Largest `painterZ - minZ` discrepancy in metres for equipment self-occlusion.
  final double maxEquipmentSelfDepthError;

  /// Row-major `width * height` mis-occlusion pixel mask (`0` = clean,
  /// `1` = body/equipment bleed, `2` = equipment self-occlusion), or empty when
  /// built with `buildMask: false`.
  final Uint8List mask;
}

/// Pure-Dart single-pass software Z-buffer occlusion oracle consuming
/// [CanvasExerciseRenderer.inspectDrawOrder].
class OcclusionValidator {
  /// Creates an [OcclusionValidator].
  OcclusionValidator({
    this.thresholds = const ValidationThresholds(),
    this.rasterWidth = defaultResolution,
    this.rasterHeight = defaultResolution,
    this.sampleFractions = defaultSampleFractions,
    this.viewpoints = OcclusionViewpoint.values,
  })  : assert(rasterWidth > 0, 'rasterWidth must be positive'),
        assert(rasterHeight > 0, 'rasterHeight must be positive');

  /// Default raster dimension (`160` px).
  static const int defaultResolution = 160;

  /// Default cycle fractions sampled per mode (`0%`, `25%`, `50%`, `75%`).
  static const List<double> defaultSampleFractions = <double>[
    0,
    0.25,
    0.50,
    0.75,
  ];

  static const int _ownerEmpty = -1;
  static const int _ownerBody = 0;
  static final Float32List _emptyPaintWeights = Float32List(0);
  static final Uint8List _emptyMask = Uint8List(0);

  /// Thresholds governing depth epsilon, pixel floor, and warn/error ratios.
  final ValidationThresholds thresholds;

  /// Raster width in pixels.
  final int rasterWidth;

  /// Raster height in pixels.
  final int rasterHeight;

  /// Cycle progress fractions in `[0, 1)` sampled for each mode.
  final List<double> sampleFractions;

  /// Camera presets evaluated for each sampled frame.
  final List<OcclusionViewpoint> viewpoints;

  // Reusable scratch buffers grown on demand to avoid per-frame GC churn.
  Float32List _minZ = Float32List(0);
  Int32List _trueOwner = Int32List(0);
  Float32List _painterZ = Float32List(0);
  Int32List _painterOwner = Int32List(0);

  /// Returns deduplicated frame indices corresponding to [sampleFractions] for
  /// a clip with [totalFrames] frames.
  List<int> sampleFrameIndices(int totalFrames) {
    if (totalFrames <= 0) return const <int>[];
    final out = <int>[];
    final seen = <int>{};
    for (final fraction in sampleFractions) {
      final frame = (totalFrames * fraction).floor().clamp(0, totalFrames - 1);
      if (seen.add(frame)) {
        out.add(frame);
      }
    }
    return out;
  }

  /// Evaluates all audited modes of [skin] with [assembler] and returns detected
  /// occlusion anomalies keyed by mode name.
  ///
  /// Short-circuits in O(1) when `assembler.instances` is empty.
  Map<String, List<AnimationAnomaly>> validateClip({
    required SkinningEngine skin,
    required SceneAssembler assembler,
    bool includeMistakes = true,
    CanvasExerciseRenderer? renderer,
  }) {
    final auditedModes = includeMistakes
        ? <String>{'good', ...skin.modes}.toList()
        : const <String>['good'];

    if (assembler.instances.isEmpty || skin.frames <= 0) {
      return <String, List<AnimationAnomaly>>{
        for (final mode in auditedModes) mode: const <AnimationAnomaly>[],
      };
    }

    final ownsRenderer = renderer == null;
    final activeRenderer = renderer ?? CanvasExerciseRenderer();
    final camera = OrbitCamera();
    try {
      return <String, List<AnimationAnomaly>>{
        for (final mode in auditedModes)
          mode: validateMode(
            skin: skin,
            assembler: assembler,
            mode: mode,
            renderer: activeRenderer,
            camera: camera,
          ),
      };
    } finally {
      if (ownsRenderer) activeRenderer.dispose();
    }
  }

  /// Evaluates [mode] across sampled keyframes and [viewpoints] and returns the
  /// worst anomaly per occlusion [AnomalyKind], sorted worst-first.
  ///
  /// Short-circuits in O(1) when `assembler.instances` is empty.
  List<AnimationAnomaly> validateMode({
    required SkinningEngine skin,
    required SceneAssembler assembler,
    required String mode,
    CanvasExerciseRenderer? renderer,
    OrbitCamera? camera,
  }) {
    if (assembler.instances.isEmpty || skin.frames <= 0) {
      return const <AnimationAnomaly>[];
    }

    final ownsRenderer = renderer == null;
    final activeRenderer = renderer ?? CanvasExerciseRenderer();
    final activeCamera = camera ?? OrbitCamera();
    final weights = <String, double>{mode: 1.0};
    final size = Size(rasterWidth.toDouble(), rasterHeight.toDouble());
    final scene = _buildScene(skin, activeCamera, assembler);

    final worstByKind = <AnomalyKind, AnimationAnomaly>{};
    final totalPixelsByKind = <AnomalyKind, int>{};

    try {
      for (final frame in sampleFrameIndices(skin.frames)) {
        skin.pose(frame, weights: weights);
        assembler.updateTransforms(skin);

        for (final viewpoint in viewpoints) {
          final frameResult = _evaluateViewpoint(
            skin: skin,
            renderer: activeRenderer,
            camera: activeCamera,
            scene: scene,
            size: size,
            viewpoint: viewpoint,
            buildMask: false,
          );
          final detected = classifyFrameResult(
            frameResult,
            mode: mode,
            frame: frame,
          );
          for (final candidate in detected) {
            totalPixelsByKind[candidate.kind] =
                (totalPixelsByKind[candidate.kind] ?? 0) +
                    candidate.affectedCount;
            final current = worstByKind[candidate.kind];
            if (current == null || compareAnomalies(candidate, current) < 0) {
              worstByKind[candidate.kind] = candidate;
            }
          }
        }
      }
    } finally {
      if (ownsRenderer) activeRenderer.dispose();
    }

    final anomalies = <AnimationAnomaly>[
      for (final entry in worstByKind.entries)
        entry.value.copyWith(affectedCount: totalPixelsByKind[entry.key]),
    ]..sort(compareAnomalies);
    return anomalies;
  }

  /// Rasterizes a single posed [frame] in [mode] from [viewpoint] and returns
  /// the per-pixel mis-occlusion result and `rasterWidth x rasterHeight` mask.
  ///
  /// When [targetKind] is provided, [OcclusionFrameResult.mask] only sets
  /// non-zero entries for pixels matching that [AnomalyKind].
  OcclusionFrameResult inspectFrame({
    required SkinningEngine skin,
    required SceneAssembler assembler,
    required int frame,
    String mode = 'good',
    OcclusionViewpoint viewpoint = OcclusionViewpoint.defaultView,
    AnomalyKind? targetKind,
    CanvasExerciseRenderer? renderer,
    OrbitCamera? camera,
  }) {
    if (skin.frames <= 0 || assembler.instances.isEmpty) {
      return OcclusionFrameResult(
        width: rasterWidth,
        height: rasterHeight,
        viewpoint: viewpoint,
        coveredPixels: 0,
        bodyEquipmentWrongPixels: 0,
        equipmentSelfWrongPixels: 0,
        maxBodyEquipmentDepthError: 0,
        maxEquipmentSelfDepthError: 0,
        mask: _emptyMask,
      );
    }

    final ownsRenderer = renderer == null;
    final activeRenderer = renderer ?? CanvasExerciseRenderer();
    final activeCamera = camera ?? OrbitCamera();
    try {
      final clampedFrame = frame.clamp(0, skin.frames - 1);
      skin.pose(clampedFrame, weights: <String, double>{mode: 1.0});
      assembler.updateTransforms(skin);
      return _evaluateViewpoint(
        skin: skin,
        renderer: activeRenderer,
        camera: activeCamera,
        scene: _buildScene(skin, activeCamera, assembler),
        size: Size(rasterWidth.toDouble(), rasterHeight.toDouble()),
        viewpoint: viewpoint,
        targetKind: targetKind,
        buildMask: true,
      );
    } finally {
      if (ownsRenderer) activeRenderer.dispose();
    }
  }

  RenderSceneData _buildScene(
    SkinningEngine skin,
    OrbitCamera camera,
    SceneAssembler assembler,
  ) =>
      RenderSceneData(
        skin: skin,
        camera: camera,
        equipment: assembler.instances,
        paintWeights: _emptyPaintWeights,
        theme: ExerciseTheme.softBlue,
        accent: const Color(0xFFFF5A4E),
        isMistakeHighlight: false,
      );

  OcclusionFrameResult _evaluateViewpoint({
    required SkinningEngine skin,
    required CanvasExerciseRenderer renderer,
    required OrbitCamera camera,
    required RenderSceneData scene,
    required Size size,
    required OcclusionViewpoint viewpoint,
    required bool buildMask,
    AnomalyKind? targetKind,
  }) {
    viewpoint.applyToCamera(
      camera,
      framing: skin.clip.header.camera,
      bounds: skin.clip.header.bounds,
    );
    final order = renderer.inspectDrawOrder(size, scene);
    return evaluateDrawOrder(
      order,
      viewpoint: viewpoint,
      targetKind: targetKind,
      buildMask: buildMask,
    );
  }

  /// Rasterizes [order] in a single pass, updating both the ground-truth Z-buffer
  /// and painter-order buffer, and returns pixel counts plus the optional
  /// mis-occlusion [OcclusionFrameResult.mask].
  OcclusionFrameResult evaluateDrawOrder(
    RenderDrawOrder order, {
    OcclusionViewpoint viewpoint = OcclusionViewpoint.defaultView,
    AnomalyKind? targetKind,
    bool buildMask = true,
  }) {
    final width = rasterWidth;
    final height = rasterHeight;
    final pixelCount = width * height;

    if (_minZ.length < pixelCount) {
      _minZ = Float32List(pixelCount);
      _trueOwner = Int32List(pixelCount);
      _painterZ = Float32List(pixelCount);
      _painterOwner = Int32List(pixelCount);
    }
    final minZ = _minZ..fillRange(0, pixelCount, double.infinity);
    final trueOwner = _trueOwner..fillRange(0, pixelCount, _ownerEmpty);
    final painterZ = _painterZ..fillRange(0, pixelCount, double.infinity);
    final painterOwner = _painterOwner..fillRange(0, pixelCount, _ownerEmpty);

    for (final call in order.drawCalls) {
      final isBody = call.isBody;
      final xy = isBody ? order.bodyXY : order.solidXY;
      final depth = isBody ? order.bodyDepth : order.solidDepth;
      final instIds = isBody ? null : order.solidVertexInstanceIds;
      final indices = call.indices;
      final maxVert = math.min(xy.length ~/ 2, depth.length);

      for (var i = 0; i + 2 < indices.length; i += 3) {
        final i0 = indices[i];
        final i1 = indices[i + 1];
        final i2 = indices[i + 2];
        if (i0 >= maxVert || i1 >= maxVert || i2 >= maxVert) continue;

        final z0 = depth[i0];
        final z1 = depth[i1];
        final z2 = depth[i2];
        if (!z0.isFinite ||
            !z1.isFinite ||
            !z2.isFinite ||
            z0 <= 0.0 ||
            z1 <= 0.0 ||
            z2 <= 0.0) {
          continue;
        }

        final x0 = xy[i0 * 2];
        final y0 = xy[i0 * 2 + 1];
        final x1 = xy[i1 * 2];
        final y1 = xy[i1 * 2 + 1];
        final x2 = xy[i2 * 2];
        final y2 = xy[i2 * 2 + 1];
        if (!x0.isFinite ||
            !y0.isFinite ||
            !x1.isFinite ||
            !y1.isFinite ||
            !x2.isFinite ||
            !y2.isFinite) {
          continue;
        }

        final area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
        if (area.abs() < 1e-6) continue;

        final int owner;
        if (isBody) {
          owner = _ownerBody;
        } else {
          if (instIds == null || i0 >= instIds.length) continue;
          final instId = instIds[i0];
          if (instId < 0) continue;
          owner = 1 + instId;
        }

        final minX = math.max(0, math.min(x0, math.min(x1, x2)).floor());
        final maxX = math.min(width - 1, math.max(x0, math.max(x1, x2)).ceil());
        final minY = math.max(0, math.min(y0, math.min(y1, y2)).floor());
        final maxY =
            math.min(height - 1, math.max(y0, math.max(y1, y2)).ceil());
        if (maxX < minX || maxY < minY) continue;

        final invArea = 1.0 / area;
        final invZ0 = 1.0 / z0;
        final invZ1 = 1.0 / z1;
        final invZ2 = 1.0 / z2;
        final dx12 = x2 - x1;
        final dy12 = y2 - y1;
        final dx20 = x0 - x2;
        final dy20 = y0 - y2;
        final dx01 = x1 - x0;
        final dy01 = y1 - y0;
        final isNegArea = area < 0;

        for (var py = minY; py <= maxY; py++) {
          final cy = py + 0.5;
          final rowOffset = py * width;
          for (var px = minX; px <= maxX; px++) {
            final cx = px + 0.5;
            final e0 = dx12 * (cy - y1) - dy12 * (cx - x1);
            final e1 = dx20 * (cy - y2) - dy20 * (cx - x2);
            final e2 = dx01 * (cy - y0) - dy01 * (cx - x0);

            if (isNegArea) {
              if (e0 > 0 || e1 > 0 || e2 > 0) continue;
            } else {
              if (e0 < 0 || e1 < 0 || e2 < 0) continue;
            }

            final w0 = e0 * invArea;
            final w1 = e1 * invArea;
            final w2 = e2 * invArea;
            final invZ = w0 * invZ0 + w1 * invZ1 + w2 * invZ2;
            if (invZ <= 0.0 || !invZ.isFinite) continue;

            final z = 1.0 / invZ;
            final pIdx = rowOffset + px;
            if (z < minZ[pIdx]) {
              minZ[pIdx] = z;
              trueOwner[pIdx] = owner;
            }
            painterZ[pIdx] = z;
            painterOwner[pIdx] = owner;
          }
        }
      }
    }

    final mask = buildMask ? Uint8List(pixelCount) : _emptyMask;
    final epsilon = thresholds.occlusionDepthEpsilonMeters;
    final includeBodyEq = buildMask &&
        (targetKind == null ||
            targetKind == AnomalyKind.bodyEquipmentOcclusion);
    final includeEqSelf = buildMask &&
        (targetKind == null ||
            targetKind == AnomalyKind.equipmentSelfOcclusion);

    var coveredPixels = 0;
    var bodyEqWrong = 0;
    var eqSelfWrong = 0;
    var maxBodyEqErr = 0.0;
    var maxEqSelfErr = 0.0;

    for (var i = 0; i < pixelCount; i++) {
      final tOwner = trueOwner[i];
      if (tOwner == _ownerEmpty) continue;
      coveredPixels++;

      final pOwner = painterOwner[i];
      final depthErr = painterZ[i] - minZ[i];
      if (depthErr <= epsilon) continue;

      final isBodyVsEq = (pOwner == _ownerBody && tOwner > _ownerBody) ||
          (tOwner == _ownerBody && pOwner > _ownerBody);
      if (isBodyVsEq) {
        bodyEqWrong++;
        if (depthErr > maxBodyEqErr) maxBodyEqErr = depthErr;
        if (includeBodyEq) {
          mask[i] = OcclusionFrameResult.maskBodyEquipment;
        }
      } else if (pOwner > _ownerBody && tOwner > _ownerBody) {
        eqSelfWrong++;
        if (depthErr > maxEqSelfErr) maxEqSelfErr = depthErr;
        if (includeEqSelf) {
          mask[i] = OcclusionFrameResult.maskEquipmentSelf;
        }
      }
    }

    return OcclusionFrameResult(
      width: width,
      height: height,
      viewpoint: viewpoint,
      coveredPixels: coveredPixels,
      bodyEquipmentWrongPixels: bodyEqWrong,
      equipmentSelfWrongPixels: eqSelfWrong,
      maxBodyEquipmentDepthError: maxBodyEqErr,
      maxEquipmentSelfDepthError: maxEqSelfErr,
      mask: mask,
    );
  }

  /// Classifies an [OcclusionFrameResult] against [thresholds] for [mode] at
  /// [frame], returning any triggered anomalies.
  List<AnimationAnomaly> classifyFrameResult(
    OcclusionFrameResult result, {
    required String mode,
    required int frame,
  }) {
    final anomalies = <AnimationAnomaly>[];
    final bodyEq = _classifyKind(
      kind: AnomalyKind.bodyEquipmentOcclusion,
      mode: mode,
      frame: frame,
      viewpoint: result.viewpoint,
      wrongPixels: result.bodyEquipmentWrongPixels,
      coveredPixels: result.coveredPixels,
      maxDepthError: result.maxBodyEquipmentDepthError,
      warnRatio: thresholds.bodyEquipmentOcclusionWarnRatio,
      errorRatio: thresholds.bodyEquipmentOcclusionErrorRatio,
      label: 'body/equipment depth bleed',
    );
    if (bodyEq != null) anomalies.add(bodyEq);

    final eqSelf = _classifyKind(
      kind: AnomalyKind.equipmentSelfOcclusion,
      mode: mode,
      frame: frame,
      viewpoint: result.viewpoint,
      wrongPixels: result.equipmentSelfWrongPixels,
      coveredPixels: result.coveredPixels,
      maxDepthError: result.maxEquipmentSelfDepthError,
      warnRatio: thresholds.equipmentSelfOcclusionWarnRatio,
      errorRatio: thresholds.equipmentSelfOcclusionErrorRatio,
      label: 'equipment self-occlusion',
    );
    if (eqSelf != null) anomalies.add(eqSelf);

    return anomalies;
  }

  AnimationAnomaly? _classifyKind({
    required AnomalyKind kind,
    required String mode,
    required int frame,
    required OcclusionViewpoint viewpoint,
    required int wrongPixels,
    required int coveredPixels,
    required double maxDepthError,
    required double warnRatio,
    required double errorRatio,
    required String label,
  }) {
    if (coveredPixels <= 0 ||
        wrongPixels < thresholds.occlusionMinWrongPixels) {
      return null;
    }
    final ratio = wrongPixels / coveredPixels;
    final AnomalySeverity severity;
    final double threshold;
    if (ratio >= errorRatio) {
      severity = AnomalySeverity.error;
      threshold = errorRatio;
    } else if (ratio >= warnRatio) {
      severity = AnomalySeverity.warning;
      threshold = warnRatio;
    } else {
      return null;
    }
    return AnimationAnomaly(
      kind: kind,
      severity: severity,
      mode: mode,
      frame: frame,
      metric: ratio,
      threshold: threshold,
      affectedCount: wrongPixels,
      viewpoint: viewpoint.label,
      detail: '$wrongPixels/${coveredPixels}px '
          '(${(ratio * 100).toStringAsFixed(2)}%) $label '
          '(max Δz=${maxDepthError.toStringAsFixed(3)}m)',
    );
  }
}
