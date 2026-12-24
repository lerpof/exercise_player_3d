import 'package:exercise_player_3d/src/data/exercise_data_source.dart';
import 'package:exercise_player_3d/src/engine/equipment_solver.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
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
    final built = <RenderEquipmentInstance>[];
    final h = assets.clip.header;
    final eqMap = assets.equipment;

    // 1. Stationary equipment at origin
    if (h.stationary != null && eqMap.containsKey(h.stationary)) {
      built.add(
        RenderEquipmentInstance(
          mesh: eqMap[h.stationary]!,
          transform: EquipmentTransform(),
        ),
      );
    }

    // 2. Positioned stationary pieces
    for (final piece in h.pieces) {
      final mesh = eqMap[piece.name];
      if (mesh == null) continue;
      built.add(
        RenderEquipmentInstance(
          mesh: mesh,
          transform: EquipmentTransform(
            position: vmath.Vector3.copy(piece.position),
            rotation: vmath.Quaternion.copy(piece.rotation)..normalize(),
          ),
        ),
      );
    }

    // 3. Moving prop (either held by propJoints or following <path>Bar)
    if (h.prop != null && eqMap.containsKey(h.prop)) {
      final propMesh = eqMap[h.prop]!;
      if (skin.propJoints.isNotEmpty) {
        for (final jointIdx in skin.propJoints) {
          final tr = EquipmentTransform();
          _propJointInstances.add((jointIdx, tr));
          built.add(
            RenderEquipmentInstance(mesh: propMesh, transform: tr),
          );
        }
      } else {
        final inst = RenderEquipmentInstance(
          mesh: propMesh,
          transform: EquipmentTransform(),
        );
        _barPropInstance = inst;
        built.add(inst);
      }
    }

    // 4. Moving rigid machine parts
    for (final rigidName in h.rigid) {
      final mesh = eqMap[rigidName];
      final tr = EquipmentTransform();
      _rigidTransforms.add(tr);
      if (mesh != null) {
        built.add(
          RenderEquipmentInstance(mesh: mesh, transform: tr),
        );
      }
    }

    // 5. Procedural primitive parts (fixed or moving)
    for (final part in h.parts) {
      final mesh = PrimitiveMeshFactory.build(part.shape, part.color);
      final tr = EquipmentTransform(
        scale: vmath.Vector3(part.width, 1, part.depth),
      );
      if (!part.isMoving) {
        final s = part.fixedStart!;
        final e = part.fixedEnd!;
        tr.stretchBetween([s.x, s.y, s.z, e.x, e.y, e.z], 0);
      } else {
        _movingPartTransforms.add(tr);
      }
      built.add(
        RenderEquipmentInstance(mesh: mesh, transform: tr),
      );
    }

    instances = List<RenderEquipmentInstance>.unmodifiable(built);
  }

  /// All assembled equipment and procedural part instances in render order.
  late final List<RenderEquipmentInstance> instances;

  RenderEquipmentInstance? _barPropInstance;
  final List<(int jointIndex, EquipmentTransform transform)>
      _propJointInstances = [];
  final List<EquipmentTransform> _rigidTransforms = [];
  final List<EquipmentTransform> _movingPartTransforms = [];

  /// Updates dynamic equipment transforms from the current pose of [skin].
  void updateTransforms(SkinningEngine skin) {
    final barInst = _barPropInstance;
    if (barInst != null) {
      barInst.transform.position.setFrom(skin.bar);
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
}
