import 'dart:math' as math;

import 'package:exercise_player_3d/src/data/exercise_data_source.dart';
import 'package:exercise_player_3d/src/engine/equipment_solver.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:exercise_player_3d/src/models/exercise_equipment.dart';
import 'package:exercise_player_3d/src/rendering/equipment_subdivider.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vmath;

/// Assembles renderable equipment instances for a clip and updates their
/// dynamic transforms from a posed [SkinningEngine].
class SceneAssembler {
  /// Builds all equipment and procedural part instances for [assets] bound to [skin].
  SceneAssembler({
    required ExerciseSceneAssets assets,
    required SkinningEngine skin,
  }) {
    final planned = <({
      ExerciseEquipment mesh,
      EquipmentTransform transform,
      vmath.Vector3 scale
    })>[];
    final h = assets.clip.header;
    final eqMap = assets.equipment;

    // 1. Stationary equipment at origin
    if (h.stationary != null && eqMap.containsKey(h.stationary)) {
      final tr = EquipmentTransform();
      planned.add((mesh: eqMap[h.stationary]!, transform: tr, scale: tr.scale));
    }

    // 2. Positioned stationary pieces
    for (final piece in h.pieces) {
      final mesh = eqMap[piece.name];
      if (mesh == null) continue;
      final tr = EquipmentTransform(
        position: vmath.Vector3.copy(piece.position),
        rotation: vmath.Quaternion.copy(piece.rotation)..normalize(),
      );
      planned.add((mesh: mesh, transform: tr, scale: tr.scale));
    }

    // 3. Moving prop (either held by propJoints or following <path>Bar)
    if (h.prop != null && eqMap.containsKey(h.prop)) {
      final propMesh = eqMap[h.prop]!;
      if (skin.propJoints.isNotEmpty) {
        for (final jointIdx in skin.propJoints) {
          final tr = EquipmentTransform();
          _propJointInstances.add((jointIdx, tr));
          planned.add((mesh: propMesh, transform: tr, scale: tr.scale));
        }
      } else {
        final tr = EquipmentTransform();
        _barPropTransform = tr;
        planned.add((mesh: propMesh, transform: tr, scale: tr.scale));
      }
    }

    // 4. Moving rigid machine parts
    for (final rigidName in h.rigid) {
      final mesh = eqMap[rigidName];
      final tr = EquipmentTransform();
      _rigidTransforms.add(tr);
      if (mesh != null) {
        planned.add((mesh: mesh, transform: tr, scale: tr.scale));
      }
    }

    // 5. Procedural primitive parts (fixed or moving)
    final movingMaxLengths = _estimateMovingPartMaxLengths(assets.clip, skin);
    var movingPartIndex = 0;
    for (final part in h.parts) {
      final mesh = PrimitiveMeshFactory.build(part.shape, part.color);
      final tr = EquipmentTransform(
        scale: vmath.Vector3(part.width, 1, part.depth),
      );
      final vmath.Vector3 subdivisionScale;
      if (!part.isMoving) {
        final s = part.fixedStart!;
        final e = part.fixedEnd!;
        tr.stretchBetween([s.x, s.y, s.z, e.x, e.y, e.z], 0);
        subdivisionScale = tr.visible ? tr.scale : vmath.Vector3.zero();
      } else {
        _movingPartTransforms.add(tr);
        final maxLen = movingMaxLengths[movingPartIndex++];
        subdivisionScale = vmath.Vector3(part.width, maxLen, part.depth);
      }
      planned.add((mesh: mesh, transform: tr, scale: subdivisionScale));
    }

    final subdividedMeshes = EquipmentSubdivider().subdivideScene([
      for (final item in planned) (mesh: item.mesh, scale: item.scale),
    ]);

    instances = List<RenderEquipmentInstance>.unmodifiable([
      for (var i = 0; i < planned.length; i++)
        RenderEquipmentInstance(
          mesh: subdividedMeshes[i],
          transform: planned[i].transform,
        ),
    ]);
  }

  static const double _fallbackMovingPartLength = 2;

  /// All assembled equipment and procedural part instances in render order.
  late final List<RenderEquipmentInstance> instances;

  EquipmentTransform? _barPropTransform;
  final List<(int jointIndex, EquipmentTransform transform)>
      _propJointInstances = [];
  final List<EquipmentTransform> _rigidTransforms = [];
  final List<EquipmentTransform> _movingPartTransforms = [];

  /// Updates dynamic equipment transforms from the current pose of [skin].
  void updateTransforms(SkinningEngine skin) {
    final barTr = _barPropTransform;
    if (barTr != null) {
      barTr.position.setFrom(skin.bar);
    }

    for (final (jointIdx, tr) in _propJointInstances) {
      skin.hold(jointIdx, tr.position, tr.rotation);
    }

    for (var i = 0; i < _rigidTransforms.length; i++) {
      final off = i * 7;
      if (off + 6 < skin.places.length) {
        _rigidTransforms[i].setFromPose7(skin.places, off);
      }
    }

    for (var i = 0; i < _movingPartTransforms.length; i++) {
      final off = i * 6;
      if (off + 5 < skin.ends.length) {
        _movingPartTransforms[i].stretchBetween(skin.ends, off);
      }
    }
  }

  static List<double> _estimateMovingPartMaxLengths(
    ExerciseClip clip,
    SkinningEngine skin,
  ) {
    final h = clip.header;
    final movingCount = h.parts.where((p) => p.isMoving).length;
    if (movingCount == 0) return const <double>[];

    final maxLengths = List<double>.filled(movingCount, 0);
    void recordSegment(List<double> coords, int off, int partIdx) {
      final dx = coords[off + 3] - coords[off];
      final dy = coords[off + 4] - coords[off + 1];
      final dz = coords[off + 5] - coords[off + 2];
      final lenSq = dx * dx + dy * dy + dz * dz;
      if (!lenSq.isFinite) return;
      final len = math.sqrt(lenSq);
      if (len > maxLengths[partIdx]) {
        maxLengths[partIdx] = len;
      }
    }

    for (var m = 0; m < movingCount; m++) {
      final off = m * 6;
      if (off + 5 < skin.ends.length) {
        recordSegment(skin.ends, off, m);
      }
    }

    final stride = movingCount * 6;
    for (final pathKey in h.paths.values.toSet()) {
      final section = '${pathKey}Parts';
      if (!clip.hasSection(section)) continue;
      final data = clip.float32Section(section);
      final keyCount = data.length ~/ stride;
      for (var k = 0; k < keyCount; k++) {
        final keyBase = k * stride;
        for (var m = 0; m < movingCount; m++) {
          recordSegment(data, keyBase + m * 6, m);
        }
      }
    }

    for (var m = 0; m < movingCount; m++) {
      if (maxLengths[m] <= 1e-4) {
        maxLengths[m] = _fallbackMovingPartLength;
      }
    }
    return maxLengths;
  }
}
