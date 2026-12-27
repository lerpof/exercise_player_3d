import 'dart:ui';

import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/models/body_anatomy.dart';
import 'package:vector_math/vector_math_64.dart';

/// Ray-triangle hit tester that maps a 2D tap position on the viewport to the
/// hit muscle group index (`0` = background/rest-of-body, `1..N` = muscle index)
/// or canonical anatomy muscle name.
abstract final class ExerciseHitTester {
  /// Casts a pick ray through [localPosition] inside [viewportSize] and returns
  /// the muscle group index (`1..N`) of the closest hit triangle, or `0` if the
  /// tap missed the body or hit a non-muscle region.
  static int pickMuscle({
    required Offset localPosition,
    required Size viewportSize,
    required OrbitCamera camera,
    required SkinningEngine skin,
  }) {
    final bestTri = _pickClosestTriangle(
      localPosition: localPosition,
      viewportSize: viewportSize,
      camera: camera,
      skin: skin,
    );
    if (bestTri < 0) return 0;

    // Map triangle index to muscle group using clip.header.counts (index counts).
    final indexPos = bestTri * 3;
    final counts = skin.clip.header.counts;
    var start = 0;
    for (var group = 0; group < counts.length; group++) {
      final end = start + counts[group];
      if (indexPos >= start && indexPos < end) {
        return group;
      }
      start = end;
    }
    return 0;
  }

  /// Casts a pick ray through [localPosition] inside [viewportSize] and returns
  /// the canonical muscle name from [anatomy] for the closest hit triangle, or
  /// `null` when [viewportSize] is empty or non-finite, the ray misses the
  /// mesh, or the hit triangle belongs to no muscle.
  ///
  /// [skin] must preserve `rig.indices` triangle order (as created by
  /// [SkinningEngine.restPose]). When multiple muscles overlap on the hit
  /// triangle, chooses the candidate with the highest finite clamped value in
  /// [activations], breaking ties in favor of [selectedMuscle] and then the
  /// lowest index in `anatomy.muscles`.
  static String? pickAnatomyMuscle({
    required Offset localPosition,
    required Size viewportSize,
    required OrbitCamera camera,
    required SkinningEngine skin,
    required BodyAnatomy anatomy,
    Map<String, double> activations = const {},
    String? selectedMuscle,
  }) {
    final bestTri = _pickClosestTriangle(
      localPosition: localPosition,
      viewportSize: viewportSize,
      camera: camera,
      skin: skin,
    );
    if (bestTri < 0) return null;

    final candidates = anatomy.musclesForTriangle(bestTri);
    if (candidates.isEmpty) return null;

    if (candidates.length == 1) {
      final idx = candidates.first;
      return (idx >= 0 && idx < anatomy.muscles.length)
          ? anatomy.muscles[idx]
          : null;
    }

    String? bestName;
    var bestAct = -1.0;
    var bestSelected = false;
    for (final idx in candidates) {
      if (idx < 0 || idx >= anatomy.muscles.length) continue;
      final name = anatomy.muscles[idx];
      final raw = activations[name];
      final act = (raw != null && raw.isFinite && raw > 0.0)
          ? (raw >= 1.0 ? 1.0 : raw)
          : 0.0;
      final isSelected = name == selectedMuscle;
      if (act > bestAct || (act == bestAct && isSelected && !bestSelected)) {
        bestName = name;
        bestAct = act;
        bestSelected = isSelected;
      }
    }
    return bestName;
  }

  static int _pickClosestTriangle({
    required Offset localPosition,
    required Size viewportSize,
    required OrbitCamera camera,
    required SkinningEngine skin,
  }) {
    if (!viewportSize.width.isFinite ||
        !viewportSize.height.isFinite ||
        viewportSize.width <= 0 ||
        viewportSize.height <= 0) {
      return -1;
    }

    final ratio = viewportSize.height / viewportSize.width;
    camera.place(ratio);

    final ndcX = (localPosition.dx / viewportSize.width) * 2.0 - 1.0;
    final ndcY = 1.0 - (localPosition.dy / viewportSize.height) * 2.0;
    final rayDir = camera.ray(ndcX, ndcY, ratio);
    final rayOrigin = camera.eye;

    final points = skin.points;
    final triangles = skin.triangles;
    final triCount = triangles.length ~/ 3;

    var bestT = double.infinity;
    var bestTri = -1;

    final ox = rayOrigin.x;
    final oy = rayOrigin.y;
    final oz = rayOrigin.z;
    final dx = rayDir.x;
    final dy = rayDir.y;
    final dz = rayDir.z;

    // Möller–Trumbore ray-triangle intersection across posed seamless triangles.
    for (var tri = 0; tri < triCount; tri++) {
      final t3 = tri * 3;
      final a = triangles[t3] * 3;
      final b = triangles[t3 + 1] * 3;
      final c = triangles[t3 + 2] * 3;

      final v0x = points[a];
      final v0y = points[a + 1];
      final v0z = points[a + 2];

      final e1x = points[b] - v0x;
      final e1y = points[b + 1] - v0y;
      final e1z = points[b + 2] - v0z;

      final e2x = points[c] - v0x;
      final e2y = points[c + 1] - v0y;
      final e2z = points[c + 2] - v0z;

      // h = cross(d, e2)
      final hx = dy * e2z - dz * e2y;
      final hy = dz * e2x - dx * e2z;
      final hz = dx * e2y - dy * e2x;

      final det = e1x * hx + e1y * hy + e1z * hz;
      if (det > -1e-7 && det < 1e-7) continue;

      final invDet = 1.0 / det;
      final sx = ox - v0x;
      final sy = oy - v0y;
      final sz = oz - v0z;

      final u = invDet * (sx * hx + sy * hy + sz * hz);
      if (u < 0.0 || u > 1.0) continue;

      // q = cross(s, e1)
      final qx = sy * e1z - sz * e1y;
      final qy = sz * e1x - sx * e1z;
      final qz = sx * e1y - sy * e1x;

      final v = invDet * (dx * qx + dy * qy + dz * qz);
      if (v < 0.0 || u + v > 1.0) continue;

      final t = invDet * (e2x * qx + e2y * qy + e2z * qz);
      if (t > 1e-4 && t < bestT) {
        bestT = t;
        bestTri = tri;
      }
    }

    return bestTri;
  }

  /// Helper for tests: projects a world [point] using [vp] into viewport [size].
  static Offset? projectPoint(Vector3 point, Matrix4 vp, Size size) {
    final v = Vector4(point.x, point.y, point.z, 1);
    vp.transform(v);
    if (v.w <= 1e-5) return null;
    final invW = 1.0 / v.w;
    final sx = (v.x * invW * 0.5 + 0.5) * size.width;
    final sy = (0.5 - v.y * invW * 0.5) * size.height;
    return Offset(sx, sy);
  }
}
