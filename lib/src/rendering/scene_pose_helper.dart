import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/paint_solver.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/models/exercise.dart';
import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:flutter/foundation.dart';

/// Pure-Dart helper for scene camera framing and muscle paint weight computation.
@internal
abstract final class ScenePoseHelper {
  /// Applies [clip] camera framing and bounds to [camera] if present.
  static void applyClipFraming(OrbitCamera camera, ExerciseClip clip) {
    final cam = clip.header.camera;
    if (cam != null) {
      camera.show(cam, clip.header.bounds);
    }
  }

  /// Computes per-vertex muscle paint weights for [skin] given optional [exercise]
  /// shares and [selectedMuscle].
  static Float32List computeMusclePaintWeights(
    SkinningEngine skin, {
    Exercise? exercise,
    int selectedMuscle = 0,
  }) {
    final muscleCount = (skin.clip.header.counts.length - 1).clamp(0, 64);
    final opacity = <double>[
      for (var i = 0; i < muscleCount; i++)
        if (exercise != null && i < exercise.muscles.length)
          exercise.muscles[i].share
        else
          1.0,
    ];
    return PaintSolver.paintMuscles(
      skin,
      opacity,
      selected: selectedMuscle,
    );
  }
}
