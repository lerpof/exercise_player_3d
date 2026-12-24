import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exercise_player_3d/src/engine/equipment_solver.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/models/exercise_equipment.dart';
import 'package:exercise_player_3d/src/rendering/exercise_theme.dart';
import 'package:flutter/painting.dart';

/// A solid equipment or procedural primitive mesh paired with its world transform.
class RenderEquipmentInstance {
  /// Creates a renderable equipment instance.
  const RenderEquipmentInstance({
    required this.mesh,
    required this.transform,
  });

  /// Geometry and material groups for this equipment piece.
  final ExerciseEquipment mesh;

  /// Current world-space transform.
  final EquipmentTransform transform;
}

/// Snapshot of posed 3D scene data passed to an [ExerciseRenderer].
class RenderSceneData {
  /// Creates a [RenderSceneData] snapshot.
  const RenderSceneData({
    required this.skin,
    required this.camera,
    required this.equipment,
    required this.paintWeights,
    required this.theme,
    required this.accent,
    required this.isMistakeHighlight,
    this.skinImage,
  });

  /// Posed skinning engine containing current `points`, `normals`, `indices`, `weld`.
  final SkinningEngine skin;

  /// Active orbit camera.
  final OrbitCamera camera;

  /// All active equipment and procedural part instances.
  final List<RenderEquipmentInstance> equipment;

  /// Per-seamless-skin-vertex highlight weights in `[0, 1]` (muscles or mistake spot).
  final Float32List paintWeights;

  /// Visual theme (backdrop, rim light, shadows).
  final ExerciseTheme theme;

  /// Accent color used for highlighted muscles or mistake spots.
  final Color accent;

  /// Whether [paintWeights] represents a mistake spot (`true`) vs muscles (`false`).
  final bool isMistakeHighlight;

  /// Optional decoded grayscale skin detail map (`skins/<sex>.jpg`).
  final ui.Image? skinImage;
}

/// Internal rendering backend abstraction so optimizations or future GPU
/// backends never leak into the public widget API.
abstract class ExerciseRenderer {
  /// Renders [scene] onto [canvas] within [size].
  void render(Canvas canvas, Size size, RenderSceneData scene);

  /// Releases any cached native/GPU resources held by this renderer.
  void dispose() {}
}
