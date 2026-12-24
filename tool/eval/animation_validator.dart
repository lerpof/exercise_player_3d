import 'dart:math' as math;
import 'dart:typed_data';

import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:vector_math/vector_math_64.dart';

/// Classification of a geometry, animation, or equipment anomaly detected
/// during Layer 1 headless validation.
enum AnomalyKind {
  /// One or more vertex positions, normals, or equipment transforms are NaN or infinite.
  nonFinite,

  /// A mesh edge stretched beyond rest-pose tolerances.
  edgeStretch,

  /// A vertex displaced abnormally far between consecutive evaluated frames.
  frameJump,

  /// A skin vertex exited the clip's declared bounding box beyond tolerance.
  boundsOverflow,

  /// A shaded vertex normal deviated from unit length.
  degenerateNormals,

  /// A moving prop, rigid piece, or procedural part had an invalid transform.
  equipmentAnomaly,

  /// Body skin and equipment triangles painted in the wrong depth order.
  bodyEquipmentOcclusion,

  /// Equipment triangles painted over closer equipment triangles in the wrong order.
  equipmentSelfOcclusion,
}

/// Severity level assigned to an [AnimationAnomaly].
enum AnomalySeverity {
  /// Minor anomaly worth inspecting; does not automatically fail hard checks.
  warning,

  /// Severe defect indicating broken skinning, geometry, or transforms.
  error,
}

/// Configurable thresholds governing [AnimationValidator] checks.
class ValidationThresholds {
  /// Creates validation thresholds with sensible defaults for human exercise rigs.
  const ValidationThresholds({
    this.edgeStretchWarnRatio = 2.5,
    this.edgeStretchErrorRatio = 4.0,
    this.edgeStretchMinWarnDelta = 0.12,
    this.edgeStretchMinErrorDelta = 0.22,
    this.edgeStretchMaxAbsolute = 0.45,
    this.minRestEdgeLength = 1e-4,
    this.frameJumpWarnMeters = 0.25,
    this.frameJumpErrorMeters = 0.45,
    this.boundsMarginWarnMeters = 0.75,
    this.boundsMarginErrorMeters = 1.5,
    this.normalLengthToleranceWarn = 0.05,
    this.normalLengthToleranceError = 0.25,
    this.equipmentBoundsMarginMeters = 2.5,
    this.quaternionNormTolerance = 0.05,
    this.occlusionDepthEpsilonMeters = 0.015,
    this.occlusionMinWrongPixels = 8,
    this.bodyEquipmentOcclusionWarnRatio = 0.005,
    this.bodyEquipmentOcclusionErrorRatio = 0.015,
    this.equipmentSelfOcclusionWarnRatio = 0.005,
    this.equipmentSelfOcclusionErrorRatio = 0.020,
  });

  /// Restores [ValidationThresholds] from a JSON map.
  factory ValidationThresholds.fromJson(Map<String, Object?> json) {
    return ValidationThresholds(
      edgeStretchWarnRatio:
          (json['edgeStretchWarnRatio'] as num?)?.toDouble() ?? 2.5,
      edgeStretchErrorRatio:
          (json['edgeStretchErrorRatio'] as num?)?.toDouble() ?? 4.0,
      edgeStretchMinWarnDelta:
          (json['edgeStretchMinWarnDelta'] as num?)?.toDouble() ?? 0.12,
      edgeStretchMinErrorDelta:
          (json['edgeStretchMinErrorDelta'] as num?)?.toDouble() ?? 0.22,
      edgeStretchMaxAbsolute:
          (json['edgeStretchMaxAbsolute'] as num?)?.toDouble() ?? 0.45,
      minRestEdgeLength:
          (json['minRestEdgeLength'] as num?)?.toDouble() ?? 1e-4,
      frameJumpWarnMeters:
          (json['frameJumpWarnMeters'] as num?)?.toDouble() ?? 0.25,
      frameJumpErrorMeters:
          (json['frameJumpErrorMeters'] as num?)?.toDouble() ?? 0.45,
      boundsMarginWarnMeters:
          (json['boundsMarginWarnMeters'] as num?)?.toDouble() ?? 0.75,
      boundsMarginErrorMeters:
          (json['boundsMarginErrorMeters'] as num?)?.toDouble() ?? 1.5,
      normalLengthToleranceWarn:
          (json['normalLengthToleranceWarn'] as num?)?.toDouble() ?? 0.05,
      normalLengthToleranceError:
          (json['normalLengthToleranceError'] as num?)?.toDouble() ?? 0.25,
      equipmentBoundsMarginMeters:
          (json['equipmentBoundsMarginMeters'] as num?)?.toDouble() ?? 2.5,
      quaternionNormTolerance:
          (json['quaternionNormTolerance'] as num?)?.toDouble() ?? 0.05,
      occlusionDepthEpsilonMeters:
          (json['occlusionDepthEpsilonMeters'] as num?)?.toDouble() ?? 0.015,
      occlusionMinWrongPixels:
          (json['occlusionMinWrongPixels'] as num?)?.toInt() ?? 8,
      bodyEquipmentOcclusionWarnRatio:
          (json['bodyEquipmentOcclusionWarnRatio'] as num?)?.toDouble() ??
              0.005,
      bodyEquipmentOcclusionErrorRatio:
          (json['bodyEquipmentOcclusionErrorRatio'] as num?)?.toDouble() ??
              0.015,
      equipmentSelfOcclusionWarnRatio:
          (json['equipmentSelfOcclusionWarnRatio'] as num?)?.toDouble() ??
              0.005,
      equipmentSelfOcclusionErrorRatio:
          (json['equipmentSelfOcclusionErrorRatio'] as num?)?.toDouble() ??
              0.020,
    );
  }

  /// Posed-to-rest edge length ratio triggering a warning.
  final double edgeStretchWarnRatio;

  /// Posed-to-rest edge length ratio triggering an error.
  final double edgeStretchErrorRatio;

  /// Minimum absolute edge elongation (`posed - rest` in metres) required
  /// before [edgeStretchWarnRatio] triggers a warning (filters sub-centimetre
  /// joint creases).
  final double edgeStretchMinWarnDelta;

  /// Minimum absolute edge elongation (`posed - rest` in metres) required
  /// before [edgeStretchErrorRatio] triggers an error.
  final double edgeStretchMinErrorDelta;

  /// Absolute edge elongation (`posed - rest` in metres) triggering an error.
  final double edgeStretchMaxAbsolute;

  /// Minimum rest-pose edge length in metres; shorter edges are ignored.
  final double minRestEdgeLength;

  /// Per-frame vertex displacement in metres triggering a warning.
  final double frameJumpWarnMeters;

  /// Per-frame vertex displacement in metres triggering an error.
  final double frameJumpErrorMeters;

  /// Distance outside `ClipHeader.bounds` in metres triggering a warning.
  final double boundsMarginWarnMeters;

  /// Distance outside `ClipHeader.bounds` in metres triggering an error.
  final double boundsMarginErrorMeters;

  /// Deviation of `|normal.length - 1|` triggering a warning.
  final double normalLengthToleranceWarn;

  /// Deviation of `|normal.length - 1|` triggering an error.
  final double normalLengthToleranceError;

  /// Distance outside `ClipHeader.bounds` in metres triggering an equipment error.
  final double equipmentBoundsMarginMeters;

  /// Deviation of `|quaternion.length - 1|` triggering an equipment error.
  final double quaternionNormTolerance;

  /// Minimum `painterZ - minZ` depth discrepancy in metres required to treat a
  /// pixel as mis-occluded.
  final double occlusionDepthEpsilonMeters;

  /// Minimum mis-occluded pixels required in a frame before occlusion ratios
  /// trigger an anomaly.
  final int occlusionMinWrongPixels;

  /// Fraction of covered pixels with body/equipment bleed triggering a warning.
  final double bodyEquipmentOcclusionWarnRatio;

  /// Fraction of covered pixels with body/equipment bleed triggering an error.
  final double bodyEquipmentOcclusionErrorRatio;

  /// Fraction of covered pixels with equipment self-occlusion triggering a warning.
  final double equipmentSelfOcclusionWarnRatio;

  /// Fraction of covered pixels with equipment self-occlusion triggering an error.
  final double equipmentSelfOcclusionErrorRatio;

  /// Serializes these thresholds to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'edgeStretchWarnRatio': edgeStretchWarnRatio,
        'edgeStretchErrorRatio': edgeStretchErrorRatio,
        'edgeStretchMinWarnDelta': edgeStretchMinWarnDelta,
        'edgeStretchMinErrorDelta': edgeStretchMinErrorDelta,
        'edgeStretchMaxAbsolute': edgeStretchMaxAbsolute,
        'minRestEdgeLength': minRestEdgeLength,
        'frameJumpWarnMeters': frameJumpWarnMeters,
        'frameJumpErrorMeters': frameJumpErrorMeters,
        'boundsMarginWarnMeters': boundsMarginWarnMeters,
        'boundsMarginErrorMeters': boundsMarginErrorMeters,
        'normalLengthToleranceWarn': normalLengthToleranceWarn,
        'normalLengthToleranceError': normalLengthToleranceError,
        'equipmentBoundsMarginMeters': equipmentBoundsMarginMeters,
        'quaternionNormTolerance': quaternionNormTolerance,
        'occlusionDepthEpsilonMeters': occlusionDepthEpsilonMeters,
        'occlusionMinWrongPixels': occlusionMinWrongPixels,
        'bodyEquipmentOcclusionWarnRatio': bodyEquipmentOcclusionWarnRatio,
        'bodyEquipmentOcclusionErrorRatio': bodyEquipmentOcclusionErrorRatio,
        'equipmentSelfOcclusionWarnRatio': equipmentSelfOcclusionWarnRatio,
        'equipmentSelfOcclusionErrorRatio': equipmentSelfOcclusionErrorRatio,
      };
}

/// Worst offender recorded for one [AnomalyKind] within a single audited mode.
class AnimationAnomaly {
  /// Creates an [AnimationAnomaly].
  const AnimationAnomaly({
    required this.kind,
    required this.severity,
    required this.mode,
    required this.frame,
    required this.metric,
    required this.threshold,
    required this.detail,
    this.affectedCount = 1,
    this.viewpoint,
  });

  /// Restores an [AnimationAnomaly] from a JSON map.
  factory AnimationAnomaly.fromJson(Map<String, Object?> json) {
    return AnimationAnomaly(
      kind: AnomalyKind.values.byName(json['kind']! as String),
      severity: AnomalySeverity.values.byName(json['severity']! as String),
      mode: json['mode']! as String,
      frame: (json['frame']! as num).toInt(),
      metric: (json['metric']! as num).toDouble(),
      threshold: (json['threshold']! as num).toDouble(),
      detail: json['detail']! as String,
      affectedCount: (json['affectedCount'] as num?)?.toInt() ?? 1,
      viewpoint: json['viewpoint'] as String?,
    );
  }

  /// Category of the detected anomaly.
  final AnomalyKind kind;

  /// Severity classification (`warning` or `error`).
  final AnomalySeverity severity;

  /// Form or mistake mode name (e.g. `'good'`, `'flare'`).
  final String mode;

  /// Zero-based frame index where the worst offender occurred.
  final int frame;

  /// Measured scalar value for the worst offender.
  final double metric;

  /// Threshold exceeded by [metric].
  final double threshold;

  /// Human-readable description of the worst offending element.
  final String detail;

  /// Total affected element occurrences for [kind] across evaluated frames of [mode].
  final int affectedCount;

  /// Optional camera viewpoint label (e.g. `'default'`, `'front'`, `'orbit+90'`)
  /// where an occlusion anomaly was detected.
  final String? viewpoint;

  /// Returns a copy with updated fields.
  AnimationAnomaly copyWith({int? affectedCount, String? viewpoint}) {
    return AnimationAnomaly(
      kind: kind,
      severity: severity,
      mode: mode,
      frame: frame,
      metric: metric,
      threshold: threshold,
      detail: detail,
      affectedCount: affectedCount ?? this.affectedCount,
      viewpoint: viewpoint ?? this.viewpoint,
    );
  }

  /// Serializes this anomaly to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'kind': kind.name,
        'severity': severity.name,
        'mode': mode,
        'frame': frame,
        'metric': metric.isFinite ? metric : 0.0,
        'threshold': threshold.isFinite ? threshold : 0.0,
        'detail': detail,
        'affectedCount': affectedCount,
        if (viewpoint != null) 'viewpoint': viewpoint,
      };
}

/// Validation result for a single form/mistake [mode] of a clip.
class ModeAuditResult {
  /// Creates a [ModeAuditResult].
  ModeAuditResult({
    required this.mode,
    required this.framesEvaluated,
    required List<AnimationAnomaly> anomalies,
  }) : anomalies = List<AnimationAnomaly>.unmodifiable(anomalies) {
    final best = _findWorstAnomaly(this.anomalies);
    worstSeverity = best?.severity;
    worstFrame = best?.frame;
  }

  /// Restores a [ModeAuditResult] from a JSON map.
  factory ModeAuditResult.fromJson(Map<String, Object?> json) {
    final rawAnomalies = json['anomalies'] as List<Object?>? ?? const [];
    return ModeAuditResult(
      mode: json['mode']! as String,
      framesEvaluated: (json['framesEvaluated']! as num).toInt(),
      anomalies: [
        for (final item in rawAnomalies)
          AnimationAnomaly.fromJson(item! as Map<String, Object?>),
      ],
    );
  }

  /// Form or mistake mode name.
  final String mode;

  /// Number of frames evaluated for this mode.
  final int framesEvaluated;

  /// Worst anomaly per [AnomalyKind] detected in this mode, sorted worst-first.
  final List<AnimationAnomaly> anomalies;

  /// Highest severity across [anomalies], or `null` if clean.
  late final AnomalySeverity? worstSeverity;

  /// Frame index of the worst anomaly, or `null` if clean.
  late final int? worstFrame;

  /// Whether this mode passed with zero anomalies.
  bool get passed => anomalies.isEmpty;

  /// Largest measured metric among [anomalies], or `0.0` if clean.
  double get worstMetric {
    var maxMetric = 0.0;
    for (final a in anomalies) {
      if (a.metric.isFinite && a.metric > maxMetric) {
        maxMetric = a.metric;
      }
    }
    return maxMetric;
  }

  /// Serializes this mode audit result to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'mode': mode,
        'framesEvaluated': framesEvaluated,
        'worstSeverity': worstSeverity?.name,
        'worstFrame': worstFrame,
        'anomalies': [for (final a in anomalies) a.toJson()],
      };
}

/// Aggregated Layer 1 validation outcome for one `(exerciseId, sex)` clip.
class ClipAuditResult {
  /// Creates a [ClipAuditResult].
  ClipAuditResult({
    required this.exerciseId,
    required this.sex,
    required this.rigName,
    required this.frameCount,
    required Map<String, ModeAuditResult> modes,
    this.loadError,
  }) : modes = Map<String, ModeAuditResult>.unmodifiable(modes) {
    final best = _findWorstAnomaly(
      this.modes.values.expand((modeResult) => modeResult.anomalies),
    );
    worstAnomaly = best;
    worstSeverity = loadError != null ? AnomalySeverity.error : best?.severity;
    worstFrame = best?.frame;
  }

  /// Restores a [ClipAuditResult] from a JSON map.
  factory ClipAuditResult.fromJson(Map<String, Object?> json) {
    final rawModes = json['modes'] as Map<String, Object?>? ?? const {};
    return ClipAuditResult(
      exerciseId: json['exerciseId']! as String,
      sex: json['sex']! as String,
      rigName: json['rigName'] as String? ?? 'unknown',
      frameCount: (json['frameCount'] as num?)?.toInt() ?? 0,
      loadError: json['loadError'] as String?,
      modes: {
        for (final entry in rawModes.entries)
          entry.key:
              ModeAuditResult.fromJson(entry.value! as Map<String, Object?>),
      },
    );
  }

  /// Exercise identifier from the catalog.
  final String exerciseId;

  /// Clip sex variant (e.g. `'male'` or `'female'`).
  final String sex;

  /// Shared body rig name from `ClipHeader.rig`.
  final String rigName;

  /// Total frame count in the clip.
  final int frameCount;

  /// Per-mode audit results keyed by mode name.
  final Map<String, ModeAuditResult> modes;

  /// Non-null when loading or parsing the clip/rig/equipment failed before validation.
  final String? loadError;

  /// Highest severity across all audited modes (or `error` when [loadError] is set).
  late final AnomalySeverity? worstSeverity;

  /// Worst anomaly across all audited modes, or `null` if clean or load-failed.
  late final AnimationAnomaly? worstAnomaly;

  /// Frame index of the worst anomaly across all audited modes, or `null`.
  late final int? worstFrame;

  /// Whether loading succeeded and every audited mode passed cleanly.
  bool get passed => loadError == null && worstSeverity == null;

  /// Whether any mode produced an error or loading failed.
  bool get hasErrors =>
      loadError != null || worstSeverity == AnomalySeverity.error;

  /// Whether at least one warning occurred with no errors or load failures.
  bool get hasWarnings =>
      loadError == null && worstSeverity == AnomalySeverity.warning;

  /// All anomalies across audited modes, sorted worst-first.
  List<AnimationAnomaly> get anomalies {
    final all = <AnimationAnomaly>[
      for (final m in modes.values) ...m.anomalies,
    ]..sort(compareAnomalies);
    return all;
  }

  /// Largest measured metric across all anomalies in this clip, or `0.0`.
  double get worstMetric {
    var maxMetric = 0.0;
    for (final m in modes.values) {
      if (m.worstMetric > maxMetric) {
        maxMetric = m.worstMetric;
      }
    }
    return maxMetric;
  }

  /// Serializes this clip audit result to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'exerciseId': exerciseId,
        'sex': sex,
        'rigName': rigName,
        'frameCount': frameCount,
        if (loadError != null) 'loadError': loadError,
        'worstSeverity': worstSeverity?.name,
        'worstFrame': worstFrame,
        'modes': {
          for (final entry in modes.entries) entry.key: entry.value.toJson(),
        },
      };
}

/// Pure-Dart Layer 1 geometry, kinematics, and equipment validator for [SkinningEngine].
class AnimationValidator {
  /// Creates an [AnimationValidator] using [thresholds].
  const AnimationValidator({
    this.thresholds = const ValidationThresholds(),
  });

  /// Thresholds governing warning and error classification.
  final ValidationThresholds thresholds;

  /// Validates [skin] across `'good'` and optionally all mistake modes.
  ///
  /// Evaluates every [frameStride]-th frame (default `1`, must be `>= 1`).
  ClipAuditResult validate(
    SkinningEngine skin, {
    String exerciseId = 'unknown',
    String sex = 'unknown',
    bool includeMistakes = true,
    int frameStride = 1,
  }) {
    if (frameStride < 1) {
      throw ArgumentError.value(frameStride, 'frameStride', 'must be >= 1');
    }

    final auditedModes = includeMistakes
        ? <String>{'good', ...skin.modes}.toList()
        : const <String>['good'];

    final precomputed = _PrecomputedMesh.fromSkin(
      skin,
      minRestEdgeLength: thresholds.minRestEdgeLength,
    );
    final vertexCount = skin.points.length ~/ 3;
    final prevPoints = Float32List(skin.points.length);
    final holdPos = Vector3.zero();
    final holdRot = Quaternion.identity();

    final modeResults = <String, ModeAuditResult>{};
    for (final mode in auditedModes) {
      modeResults[mode] = _validateMode(
        skin: skin,
        mode: mode,
        frameStride: frameStride,
        precomputed: precomputed,
        vertexCount: vertexCount,
        prevPoints: prevPoints,
        holdPos: holdPos,
        holdRot: holdRot,
      );
    }

    return ClipAuditResult(
      exerciseId: exerciseId,
      sex: sex,
      rigName: skin.clip.header.rig,
      frameCount: skin.frames,
      modes: modeResults,
    );
  }

  ModeAuditResult _validateMode({
    required SkinningEngine skin,
    required String mode,
    required int frameStride,
    required _PrecomputedMesh precomputed,
    required int vertexCount,
    required Float32List prevPoints,
    required Vector3 holdPos,
    required Quaternion holdRot,
  }) {
    final acc = <AnomalyKind, _AnomalyAccumulator>{};
    final clip = skin.clip;
    final bounds = clip.header.bounds;
    final points = skin.points;
    final normals = skin.normals;
    final totalFrames = skin.frames;

    var framesEvaluated = 0;
    var hasPrev = false;
    var prevFrame = 0;

    for (var frame = 0; frame < totalFrames; frame += frameStride) {
      framesEvaluated++;
      skin.pose(frame, weights: <String, double>{mode: 1.0});

      _checkPointsAndBoundsAndNormals(
        mode: mode,
        frame: frame,
        points: points,
        normals: normals,
        vertexCount: vertexCount,
        referencedVertices: precomputed.referencedVertices,
        bounds: bounds,
        prevPoints: prevPoints,
        hasPrev: hasPrev,
        frameDelta: frame - prevFrame,
        acc: acc,
      );

      _checkEdgeStretch(
        mode: mode,
        frame: frame,
        points: points,
        precomputed: precomputed,
        acc: acc,
      );

      _checkEquipment(
        skin: skin,
        mode: mode,
        frame: frame,
        bounds: bounds,
        holdPos: holdPos,
        holdRot: holdRot,
        acc: acc,
      );

      prevPoints.setAll(0, points);
      hasPrev = true;
      prevFrame = frame;
    }

    final anomalies = <AnimationAnomaly>[
      for (final kind in AnomalyKind.values)
        if (acc[kind]?.worst != null)
          acc[kind]!.worst!.copyWith(affectedCount: acc[kind]!.affectedCount),
    ]..sort(compareAnomalies);

    return ModeAuditResult(
      mode: mode,
      framesEvaluated: framesEvaluated,
      anomalies: anomalies,
    );
  }

  void _checkPointsAndBoundsAndNormals({
    required String mode,
    required int frame,
    required Float32List points,
    required Float32List normals,
    required int vertexCount,
    required Uint8List referencedVertices,
    required ClipBounds? bounds,
    required Float32List prevPoints,
    required bool hasPrev,
    required int frameDelta,
    required Map<AnomalyKind, _AnomalyAccumulator> acc,
  }) {
    final stepScale = frameDelta > 1 ? 1.0 / frameDelta : 1.0;

    for (var v = 0; v < vertexCount; v++) {
      final p3 = 3 * v;
      final px = points[p3];
      final py = points[p3 + 1];
      final pz = points[p3 + 2];

      final pointFinite = px.isFinite && py.isFinite && pz.isFinite;
      if (!pointFinite) {
        _recordNonFinite(
          acc,
          mode,
          frame,
          'vertex[$v] position ($px, $py, $pz)',
        );
      } else {
        if (hasPrev) {
          final ox = prevPoints[p3];
          final oy = prevPoints[p3 + 1];
          final oz = prevPoints[p3 + 2];
          if (ox.isFinite && oy.isFinite && oz.isFinite) {
            final dx = px - ox;
            final dy = py - oy;
            final dz = pz - oz;
            final jump = math.sqrt(dx * dx + dy * dy + dz * dz) * stepScale;
            if (jump >= thresholds.frameJumpErrorMeters) {
              _record(
                acc,
                AnimationAnomaly(
                  kind: AnomalyKind.frameJump,
                  severity: AnomalySeverity.error,
                  mode: mode,
                  frame: frame,
                  metric: jump,
                  threshold: thresholds.frameJumpErrorMeters,
                  detail: 'vertex[$v] jumped ${jump.toStringAsFixed(3)}m',
                ),
              );
            } else if (jump >= thresholds.frameJumpWarnMeters) {
              _record(
                acc,
                AnimationAnomaly(
                  kind: AnomalyKind.frameJump,
                  severity: AnomalySeverity.warning,
                  mode: mode,
                  frame: frame,
                  metric: jump,
                  threshold: thresholds.frameJumpWarnMeters,
                  detail: 'vertex[$v] jumped ${jump.toStringAsFixed(3)}m',
                ),
              );
            }
          }
        }

        if (bounds != null) {
          final overflow = _boundsOverflow(px, py, pz, bounds);
          if (overflow >= thresholds.boundsMarginErrorMeters) {
            _record(
              acc,
              AnimationAnomaly(
                kind: AnomalyKind.boundsOverflow,
                severity: AnomalySeverity.error,
                mode: mode,
                frame: frame,
                metric: overflow,
                threshold: thresholds.boundsMarginErrorMeters,
                detail:
                    'vertex[$v] exceeded bounds by ${overflow.toStringAsFixed(3)}m',
              ),
            );
          } else if (overflow >= thresholds.boundsMarginWarnMeters) {
            _record(
              acc,
              AnimationAnomaly(
                kind: AnomalyKind.boundsOverflow,
                severity: AnomalySeverity.warning,
                mode: mode,
                frame: frame,
                metric: overflow,
                threshold: thresholds.boundsMarginWarnMeters,
                detail:
                    'vertex[$v] exceeded bounds by ${overflow.toStringAsFixed(3)}m',
              ),
            );
          }
        }
      }

      final nx = normals[p3];
      final ny = normals[p3 + 1];
      final nz = normals[p3 + 2];
      if (!nx.isFinite || !ny.isFinite || !nz.isFinite) {
        _recordNonFinite(
          acc,
          mode,
          frame,
          'vertex[$v] normal ($nx, $ny, $nz)',
        );
      } else if (v < referencedVertices.length && referencedVertices[v] == 1) {
        final len = math.sqrt(nx * nx + ny * ny + nz * nz);
        final deviation = (len - 1.0).abs();
        if (deviation >= thresholds.normalLengthToleranceError) {
          _record(
            acc,
            AnimationAnomaly(
              kind: AnomalyKind.degenerateNormals,
              severity: AnomalySeverity.error,
              mode: mode,
              frame: frame,
              metric: deviation,
              threshold: thresholds.normalLengthToleranceError,
              detail:
                  'vertex[$v] normal length ${len.toStringAsFixed(4)} (dev ${deviation.toStringAsFixed(4)})',
            ),
          );
        } else if (deviation >= thresholds.normalLengthToleranceWarn) {
          _record(
            acc,
            AnimationAnomaly(
              kind: AnomalyKind.degenerateNormals,
              severity: AnomalySeverity.warning,
              mode: mode,
              frame: frame,
              metric: deviation,
              threshold: thresholds.normalLengthToleranceWarn,
              detail:
                  'vertex[$v] normal length ${len.toStringAsFixed(4)} (dev ${deviation.toStringAsFixed(4)})',
            ),
          );
        }
      }
    }
  }

  void _checkEdgeStretch({
    required String mode,
    required int frame,
    required Float32List points,
    required _PrecomputedMesh precomputed,
    required Map<AnomalyKind, _AnomalyAccumulator> acc,
  }) {
    final edgeA = precomputed.edgeA;
    final edgeB = precomputed.edgeB;
    final restLengths = precomputed.restLengths;

    for (var e = 0; e < edgeA.length; e++) {
      final a3 = 3 * edgeA[e];
      final b3 = 3 * edgeB[e];
      final dx = points[b3] - points[a3];
      final dy = points[b3 + 1] - points[a3 + 1];
      final dz = points[b3 + 2] - points[a3 + 2];
      final posedLen = math.sqrt(dx * dx + dy * dy + dz * dz);
      if (!posedLen.isFinite) continue;

      final restLen = restLengths[e];
      final ratio = posedLen / restLen;
      final stretchDelta = posedLen - restLen;

      if (ratio >= thresholds.edgeStretchErrorRatio &&
          stretchDelta >= thresholds.edgeStretchMinErrorDelta) {
        _record(
          acc,
          AnimationAnomaly(
            kind: AnomalyKind.edgeStretch,
            severity: AnomalySeverity.error,
            mode: mode,
            frame: frame,
            metric: ratio,
            threshold: thresholds.edgeStretchErrorRatio,
            detail:
                'edge(${edgeA[e]},${edgeB[e]}) ratio=${ratio.toStringAsFixed(2)}x (${restLen.toStringAsFixed(4)}m->${posedLen.toStringAsFixed(4)}m)',
          ),
        );
      } else if (stretchDelta >= thresholds.edgeStretchMaxAbsolute) {
        _record(
          acc,
          AnimationAnomaly(
            kind: AnomalyKind.edgeStretch,
            severity: AnomalySeverity.error,
            mode: mode,
            frame: frame,
            metric: stretchDelta,
            threshold: thresholds.edgeStretchMaxAbsolute,
            detail:
                'edge(${edgeA[e]},${edgeB[e]}) delta=+${stretchDelta.toStringAsFixed(3)}m (${ratio.toStringAsFixed(2)}x)',
          ),
        );
      } else if (ratio >= thresholds.edgeStretchWarnRatio &&
          stretchDelta >= thresholds.edgeStretchMinWarnDelta) {
        _record(
          acc,
          AnimationAnomaly(
            kind: AnomalyKind.edgeStretch,
            severity: AnomalySeverity.warning,
            mode: mode,
            frame: frame,
            metric: ratio,
            threshold: thresholds.edgeStretchWarnRatio,
            detail:
                'edge(${edgeA[e]},${edgeB[e]}) ratio=${ratio.toStringAsFixed(2)}x (${restLen.toStringAsFixed(4)}m->${posedLen.toStringAsFixed(4)}m)',
          ),
        );
      }
    }
  }

  void _checkEquipment({
    required SkinningEngine skin,
    required String mode,
    required int frame,
    required ClipBounds? bounds,
    required Vector3 holdPos,
    required Quaternion holdRot,
    required Map<AnomalyKind, _AnomalyAccumulator> acc,
  }) {
    final header = skin.clip.header;

    // 1. Free bar prop (prop set without propJoints).
    if (header.prop != null && skin.propJoints.isEmpty) {
      final bar = skin.bar;
      if (!_isVectorFinite(bar)) {
        _recordNonFinite(
          acc,
          mode,
          frame,
          'bar(${bar.x}, ${bar.y}, ${bar.z})',
        );
      } else if (bounds != null) {
        _checkEquipmentBounds(
          acc,
          mode,
          frame,
          _boundsOverflow(bar.x, bar.y, bar.z, bounds),
          'bar[${header.prop}]',
        );
      }
    }

    // 2. Joint-held props.
    if (header.prop != null && skin.propJoints.isNotEmpty) {
      for (final jointIdx in skin.propJoints) {
        skin.hold(jointIdx, holdPos, holdRot);
        if (!_isVectorFinite(holdPos) || !_isQuaternionFinite(holdRot)) {
          _recordNonFinite(
            acc,
            mode,
            frame,
            'propJoint[$jointIdx] non-finite transform',
          );
          continue;
        }
        _checkQuaternionNorm(
          acc,
          mode,
          frame,
          holdRot.length,
          'propJoint[$jointIdx]',
        );
        if (bounds != null) {
          _checkEquipmentBounds(
            acc,
            mode,
            frame,
            _boundsOverflow(holdPos.x, holdPos.y, holdPos.z, bounds),
            'propJoint[$jointIdx]',
          );
        }
      }
    }

    // 3. Moving procedural parts (`ends`: 6 floats per part).
    final ends = skin.ends;
    final movingCount = ends.length ~/ 6;
    for (var i = 0; i < movingCount; i++) {
      final off = i * 6;
      final x0 = ends[off];
      final y0 = ends[off + 1];
      final z0 = ends[off + 2];
      final x1 = ends[off + 3];
      final y1 = ends[off + 4];
      final z1 = ends[off + 5];
      if (!x0.isFinite ||
          !y0.isFinite ||
          !z0.isFinite ||
          !x1.isFinite ||
          !y1.isFinite ||
          !z1.isFinite) {
        _recordNonFinite(acc, mode, frame, 'part[$i] non-finite endpoints');
        continue;
      }
      final dx = x1 - x0;
      final dy = y1 - y0;
      final dz = z1 - z0;
      final len = math.sqrt(dx * dx + dy * dy + dz * dz);
      // Matches EquipmentTransform.stretchBetween visibility threshold.
      if (len > 1e-4 && bounds != null) {
        final overflow = math.max(
          _boundsOverflow(x0, y0, z0, bounds),
          _boundsOverflow(x1, y1, z1, bounds),
        );
        _checkEquipmentBounds(acc, mode, frame, overflow, 'part[$i] endpoint');
      }
    }

    // 4. Moving rigid equipment transforms (`places`: 7 floats per rigid part).
    final places = skin.places;
    final rigidCount = places.length ~/ 7;
    for (var i = 0; i < rigidCount; i++) {
      final off = i * 7;
      final px = places[off];
      final py = places[off + 1];
      final pz = places[off + 2];
      final qx = places[off + 3];
      final qy = places[off + 4];
      final qz = places[off + 5];
      final qw = places[off + 6];
      final name = i < header.rigid.length ? header.rigid[i] : '#$i';

      if (!px.isFinite ||
          !py.isFinite ||
          !pz.isFinite ||
          !qx.isFinite ||
          !qy.isFinite ||
          !qz.isFinite ||
          !qw.isFinite) {
        _recordNonFinite(
          acc,
          mode,
          frame,
          'rigid[$name] non-finite transform',
        );
        continue;
      }

      final qNorm = math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
      _checkQuaternionNorm(acc, mode, frame, qNorm, 'rigid[$name]');
      if (bounds != null) {
        _checkEquipmentBounds(
          acc,
          mode,
          frame,
          _boundsOverflow(px, py, pz, bounds),
          'rigid[$name]',
        );
      }
    }

    // 5. Stationary pieces and fixed parts (validate once on first frame).
    if (frame == 0 && header.pieces.isNotEmpty) {
      for (final piece in header.pieces) {
        final p = piece.position;
        final r = piece.rotation;
        if (!_isVectorFinite(p) || !_isQuaternionFinite(r)) {
          _recordNonFinite(
            acc,
            mode,
            frame,
            'piece[${piece.name}] non-finite transform',
          );
          continue;
        }
        _checkQuaternionNorm(
          acc,
          mode,
          frame,
          r.length,
          'piece[${piece.name}]',
        );
        if (bounds != null) {
          _checkEquipmentBounds(
            acc,
            mode,
            frame,
            _boundsOverflow(p.x, p.y, p.z, bounds),
            'piece[${piece.name}]',
          );
        }
      }
    }

    if (frame == 0 && header.parts.isNotEmpty) {
      for (var i = 0; i < header.parts.length; i++) {
        final part = header.parts[i];
        final start = part.fixedStart;
        final end = part.fixedEnd;
        if (start == null && end == null) continue;
        if ((start != null && !_isVectorFinite(start)) ||
            (end != null && !_isVectorFinite(end))) {
          _recordNonFinite(
            acc,
            mode,
            frame,
            'fixed part[$i] non-finite endpoint',
          );
          continue;
        }
        if (bounds != null) {
          final o0 = start != null
              ? _boundsOverflow(start.x, start.y, start.z, bounds)
              : 0.0;
          final o1 =
              end != null ? _boundsOverflow(end.x, end.y, end.z, bounds) : 0.0;
          _checkEquipmentBounds(
            acc,
            mode,
            frame,
            math.max(o0, o1),
            'fixed part[$i] endpoint',
          );
        }
      }
    }
  }

  void _checkEquipmentBounds(
    Map<AnomalyKind, _AnomalyAccumulator> acc,
    String mode,
    int frame,
    double overflow,
    String label,
  ) {
    if (overflow >= thresholds.equipmentBoundsMarginMeters) {
      _record(
        acc,
        AnimationAnomaly(
          kind: AnomalyKind.equipmentAnomaly,
          severity: AnomalySeverity.error,
          mode: mode,
          frame: frame,
          metric: overflow,
          threshold: thresholds.equipmentBoundsMarginMeters,
          detail: '$label outside bounds by ${overflow.toStringAsFixed(3)}m',
        ),
      );
    }
  }

  void _checkQuaternionNorm(
    Map<AnomalyKind, _AnomalyAccumulator> acc,
    String mode,
    int frame,
    double qNorm,
    String label,
  ) {
    final qDev = (qNorm - 1.0).abs();
    if (qDev >= thresholds.quaternionNormTolerance) {
      _record(
        acc,
        AnimationAnomaly(
          kind: AnomalyKind.equipmentAnomaly,
          severity: AnomalySeverity.error,
          mode: mode,
          frame: frame,
          metric: qDev,
          threshold: thresholds.quaternionNormTolerance,
          detail:
              '$label quaternion norm=${qNorm.toStringAsFixed(4)} (dev ${qDev.toStringAsFixed(4)})',
        ),
      );
    }
  }

  static void _recordNonFinite(
    Map<AnomalyKind, _AnomalyAccumulator> acc,
    String mode,
    int frame,
    String detail,
  ) {
    _record(
      acc,
      AnimationAnomaly(
        kind: AnomalyKind.nonFinite,
        severity: AnomalySeverity.error,
        mode: mode,
        frame: frame,
        metric: 1,
        threshold: 0,
        detail: detail,
      ),
    );
  }

  static bool _isVectorFinite(Vector3 v) =>
      v.x.isFinite && v.y.isFinite && v.z.isFinite;

  static bool _isQuaternionFinite(Quaternion q) =>
      q.x.isFinite && q.y.isFinite && q.z.isFinite && q.w.isFinite;

  static void _record(
    Map<AnomalyKind, _AnomalyAccumulator> acc,
    AnimationAnomaly candidate,
  ) {
    final bucket = acc.putIfAbsent(candidate.kind, _AnomalyAccumulator.new)
      ..affectedCount += 1;
    final current = bucket.worst;
    if (current == null || _isWorseAnomaly(candidate, current)) {
      bucket.worst = candidate;
    }
  }

  static double _boundsOverflow(
    double x,
    double y,
    double z,
    ClipBounds bounds,
  ) {
    final dx = x < bounds.min.x
        ? bounds.min.x - x
        : (x > bounds.max.x ? x - bounds.max.x : 0.0);
    final dy = y < bounds.min.y
        ? bounds.min.y - y
        : (y > bounds.max.y ? y - bounds.max.y : 0.0);
    final dz = z < bounds.min.z
        ? bounds.min.z - z
        : (z > bounds.max.z ? z - bounds.max.z : 0.0);
    if (dx == 0.0 && dy == 0.0 && dz == 0.0) return 0;
    return math.sqrt(dx * dx + dy * dy + dz * dz);
  }
}

/// Compares two anomalies so worse anomalies sort earlier (`< 0`).
///
/// Higher [AnomalySeverity] wins, then [AnomalyKind.nonFinite], then higher
/// normalized ratio (`threshold > 0 ? metric / threshold : metric`), then raw
/// [AnimationAnomaly.metric].
int compareAnomalies(AnimationAnomaly a, AnimationAnomaly b) {
  if (_isWorseAnomaly(a, b)) return -1;
  if (_isWorseAnomaly(b, a)) return 1;
  return 0;
}

AnimationAnomaly? _findWorstAnomaly(Iterable<AnimationAnomaly> anomalies) {
  AnimationAnomaly? best;
  for (final a in anomalies) {
    if (best == null || _isWorseAnomaly(a, best)) {
      best = a;
    }
  }
  return best;
}

bool _isWorseAnomaly(AnimationAnomaly a, AnimationAnomaly b) {
  if (a.severity.index != b.severity.index) {
    return a.severity.index > b.severity.index;
  }
  final aNonFinite = a.kind == AnomalyKind.nonFinite;
  final bNonFinite = b.kind == AnomalyKind.nonFinite;
  if (aNonFinite != bNonFinite) {
    return aNonFinite;
  }
  final aScore = a.threshold > 0 ? a.metric / a.threshold : a.metric;
  final bScore = b.threshold > 0 ? b.metric / b.threshold : b.metric;
  if (aScore != bScore) {
    return aScore > bScore;
  }
  if (a.metric != b.metric) {
    return a.metric > b.metric;
  }
  return false;
}

class _AnomalyAccumulator {
  int affectedCount = 0;
  AnimationAnomaly? worst;
}

class _PrecomputedMesh {
  _PrecomputedMesh({
    required this.edgeA,
    required this.edgeB,
    required this.restLengths,
    required this.referencedVertices,
  });

  factory _PrecomputedMesh.fromSkin(
    SkinningEngine skin, {
    required double minRestEdgeLength,
  }) {
    final rest = skin.restPoints;
    final tris = skin.triangles;
    final vertexCount = rest.length ~/ 3;
    final referenced = Uint8List(vertexCount);

    final seenEdges = <int>{};
    final aList = <int>[];
    final bList = <int>[];
    final lenList = <double>[];

    void addEdge(int u, int v) {
      if (u == v || u >= vertexCount || v >= vertexCount) return;
      final minV = u < v ? u : v;
      final maxV = u < v ? v : u;
      final key = (minV << 16) | maxV;
      if (!seenEdges.add(key)) return;

      final a3 = 3 * minV;
      final b3 = 3 * maxV;
      final dx = rest[b3] - rest[a3];
      final dy = rest[b3 + 1] - rest[a3 + 1];
      final dz = rest[b3 + 2] - rest[a3 + 2];
      final len = math.sqrt(dx * dx + dy * dy + dz * dz);
      if (!len.isFinite || len < minRestEdgeLength) return;

      aList.add(minV);
      bList.add(maxV);
      lenList.add(len);
    }

    for (var i = 0; i + 2 < tris.length; i += 3) {
      final t0 = tris[i];
      final t1 = tris[i + 1];
      final t2 = tris[i + 2];
      if (t0 < vertexCount) referenced[t0] = 1;
      if (t1 < vertexCount) referenced[t1] = 1;
      if (t2 < vertexCount) referenced[t2] = 1;
      addEdge(t0, t1);
      addEdge(t1, t2);
      addEdge(t2, t0);
    }

    return _PrecomputedMesh(
      edgeA: Uint16List.fromList(aList),
      edgeB: Uint16List.fromList(bList),
      restLengths: Float64List.fromList(lenList),
      referencedVertices: referenced,
    );
  }

  final Uint16List edgeA;
  final Uint16List edgeB;
  final Float64List restLengths;
  final Uint8List referencedVertices;
}
