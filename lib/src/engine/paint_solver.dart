import 'dart:math' as math;
import 'dart:typed_data';

import 'package:exercise_player_3d/src/engine/skinning_engine.dart';

/// Vertex-triangle adjacency ring on the seamless skin mesh.
class VertexRing {
  /// Builds the adjacency ring for [skin].
  VertexRing(SkinningEngine skin)
      : start = Int32List(skin.spans.length + 1),
        pairs = Int32List(2 * skin.triangles.length) {
    final triangles = skin.triangles;
    for (var i = 0; i < triangles.length; i++) {
      start[triangles[i] + 1]++;
    }
    for (var i = 1; i < start.length; i++) {
      start[i] += start[i - 1];
    }
    final cursor = Int32List.fromList(start);
    for (var i = 0; i < triangles.length; i++) {
      final first = i - (i % 3);
      final v = triangles[i];
      final k = 2 * cursor[v]++;
      pairs[k] = triangles[first + ((i + 1) % 3)];
      pairs[k + 1] = triangles[first + ((i + 2) % 3)];
    }
  }

  /// Start offset in [pairs] (counted in pairs) for each skin vertex.
  final Int32List start;

  /// Adjacent vertex index pairs `(vNext, vPrev)` for each incident triangle.
  final Int32List pairs;
}

/// Computes per-vertex paint intensities (`[0, 1]`) for muscle highlighting and
/// geodesic mistake spots.
abstract final class PaintSolver {
  /// Computes per-skin-vertex muscle highlight weights in `[0, 1]`.
  ///
  /// [opacity] provides one weight per muscle group (`1..N`).
  /// When [selected] is `0`, all muscles are shown; when `1..N`, only that
  /// muscle group is highlighted.
  static Float32List paintMuscles(
    SkinningEngine skin,
    List<double> opacity, {
    int selected = 0,
  }) {
    final triangles = skin.triangles;
    final vertCount = skin.spans.length;
    final weights = Float32List(vertCount);
    final share = Float32List(vertCount);
    final counts = skin.clip.header.counts;

    var offset = 0;
    for (var group = 0; group < counts.length; group++) {
      final size = counts[group];
      final visible = group > 0 && (selected == 0 || selected == group);
      final raw =
          (visible && (group - 1) < opacity.length) ? opacity[group - 1] : 0.0;
      final t = (raw / 0.8).clamp(0.0, 1.0);
      // Inverse of smoothstep so downstream smoothstep yields linear perception.
      final level =
          t == 0.0 ? 0.0 : 0.5 - math.sin(math.asin(1.0 - 2.0 * t) / 3.0);
      final end = math.min(offset + size, triangles.length);
      for (var i = offset; i < end; i++) {
        final v = triangles[i];
        weights[v] += level;
        share[v] += 1.0;
      }
      offset += size;
    }

    for (var i = 0; i < vertCount; i++) {
      share[i] = 1.0 / math.max(1.0, share[i]);
      weights[i] *= share[i];
    }

    // 6-pass surface smoothing along seamless skin topology.
    final next = Float32List(vertCount);
    for (var pass = 0; pass < 6; pass++) {
      for (var i = 0; i < triangles.length; i += 3) {
        final a = triangles[i];
        final b = triangles[i + 1];
        final c = triangles[i + 2];
        final avg = (weights[a] + weights[b] + weights[c]) / 3.0;
        next[a] += avg;
        next[b] += avg;
        next[c] += avg;
      }
      for (var i = 0; i < vertCount; i++) {
        weights[i] = next[i] * share[i];
      }
      next.fillRange(0, vertCount, 0);
    }
    return weights;
  }

  /// Computes a geodesic fade-out mask (`[0, 1]`) from the mistake [region]
  /// (`<region>L` / `<region>R`) up to [radius] metres along the posed skin.
  ///
  /// Returns `null` if the clip has no vertices for [region].
  static Float32List? paintSpot(
    SkinningEngine skin,
    String region,
    double radius, {
    VertexRing? ring,
  }) {
    final seeds = skin.clip.regionVertices(region);
    if (seeds.isEmpty || radius <= 0) return null;

    final p = skin.points;
    final vertCount = skin.spans.length;
    final distance = Float32List(vertCount)
      ..fillRange(0, vertCount, double.infinity);

    var frontier = <int>[];
    for (final s in seeds) {
      if (s >= 0 && s < vertCount && distance[s] != 0.0) {
        distance[s] = 0.0;
        frontier.add(s);
      }
    }

    final adjacency = ring ?? VertexRing(skin);
    while (frontier.isNotEmpty) {
      final next = <int>[];
      for (final a in frontier) {
        final a3 = 3 * a;
        final ax = p[a3];
        final ay = p[a3 + 1];
        final az = p[a3 + 2];
        final begin = adjacency.start[a];
        final end = adjacency.start[a + 1];
        for (var k = begin; k < end; k++) {
          final b = adjacency.pairs[2 * k];
          final b3 = 3 * b;
          final dx = ax - p[b3];
          final dy = ay - p[b3 + 1];
          final dz = az - p[b3 + 2];
          final d = distance[a] + math.sqrt(dx * dx + dy * dy + dz * dz);
          if (d < radius && d < distance[b]) {
            distance[b] = d;
            next.add(b);
          }
        }
      }
      frontier = next;
    }

    final out = Float32List(vertCount);
    for (var i = 0; i < vertCount; i++) {
      final d = distance[i];
      out[i] = d < radius ? math.max(0, 1.0 - d / radius) : 0;
    }
    return out;
  }
}
