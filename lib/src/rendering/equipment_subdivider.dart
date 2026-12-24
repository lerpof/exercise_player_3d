import 'dart:math' as math;
import 'dart:typed_data';

import 'package:exercise_player_3d/src/models/exercise_equipment.dart';
import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math_64.dart';

@immutable
class _SubdivisionKey {
  const _SubdivisionKey(
    this.mesh,
    this.sx,
    this.sy,
    this.sz,
    this.maxEdgeLength,
  );

  final ExerciseEquipment mesh;
  final double sx;
  final double sy;
  final double sz;
  final double maxEdgeLength;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _SubdivisionKey &&
          identical(mesh, other.mesh) &&
          sx == other.sx &&
          sy == other.sy &&
          sz == other.sz &&
          maxEdgeLength == other.maxEdgeLength;

  @override
  int get hashCode => Object.hash(
        identityHashCode(mesh),
        sx,
        sy,
        sz,
        maxEdgeLength,
      );
}

/// Pure-Dart load-time longest-edge triangle subdivider for [ExerciseEquipment]
/// meshes and procedural parts.
@internal
class EquipmentSubdivider {
  /// Creates an [EquipmentSubdivider] targeting [targetMaxEdgeLength] metres
  /// while keeping total scene solid vertices within [maxTotalVertices].
  EquipmentSubdivider({
    this.targetMaxEdgeLength = defaultMaxEdgeLength,
    this.maxTotalVertices = defaultMaxTotalVertices,
  })  : assert(targetMaxEdgeLength > 0, 'targetMaxEdgeLength must be positive'),
        assert(maxTotalVertices > 0, 'maxTotalVertices must be positive'),
        assert(
          maxTotalVertices <= maxUint16Vertices,
          'maxTotalVertices must not exceed Uint16 vertex ceiling',
        );

  /// Default target world-space maximum triangle edge length in metres (`0.08 m`).
  static const double defaultMaxEdgeLength = 0.08;

  /// Default scene-wide solid vertex budget (`60,000`), safely below
  /// `Canvas.drawVertices`'s `65,535` `Uint16List` ceiling.
  static const int defaultMaxTotalVertices = 60000;

  /// Hard `Uint16List` vertex ceiling (`65,535`).
  static const int maxUint16Vertices = 65535;

  /// Target maximum world-scaled triangle edge length in metres.
  final double targetMaxEdgeLength;

  /// Maximum total solid vertices allowed across a subdivided scene.
  final int maxTotalVertices;

  final Map<_SubdivisionKey, ExerciseEquipment> _cache = {};

  /// Subdivides [mesh] under world [scale] until every triangle's longest
  /// scaled edge is at most [maxEdgeLength] (defaults to [targetMaxEdgeLength]),
  /// backing off cleanly if a single mesh would exceed [maxUint16Vertices].
  ///
  /// Returns [mesh] unchanged when every triangle already fits or when
  /// [mesh] already meets or exceeds [maxUint16Vertices].
  ExerciseEquipment subdivide(
    ExerciseEquipment mesh, {
    Vector3? scale,
    double? maxEdgeLength,
  }) {
    final requestedEdge = maxEdgeLength ?? targetMaxEdgeLength;
    assert(requestedEdge > 0, 'maxEdgeLength must be positive');

    final sx = (scale?.x.abs() ?? 1.0) + 0.0;
    final sy = (scale?.y.abs() ?? 1.0) + 0.0;
    final sz = (scale?.z.abs() ?? 1.0) + 0.0;

    final requestedKey = _SubdivisionKey(mesh, sx, sy, sz, requestedEdge);
    final cached = _cache[requestedKey];
    if (cached != null) return cached;

    if (mesh.vertexCount >= maxUint16Vertices) {
      return _cache[requestedKey] = mesh;
    }

    for (final edgeLen in _backoffSequence(requestedEdge)) {
      final result = _subdivideWithCache(
        mesh,
        sx: sx,
        sy: sy,
        sz: sz,
        maxEdgeLength: edgeLen,
        vertexCap: maxUint16Vertices,
      );
      if (result != null) {
        return _cache[requestedKey] = result;
      }
    }
    return _cache[requestedKey] = mesh;
  }

  /// Subdivides all [items] for a scene while keeping the summed vertex count
  /// across every instance within [maxTotalVertices].
  ///
  /// If subdividing at [targetMaxEdgeLength] exceeds [maxTotalVertices], backs
  /// off `maxEdgeLength` uniformly (`0.08 -> 0.12 -> 0.16 -> 0.24 -> 0.36 -> ...`)
  /// until all instances fit without truncating any instance.
  List<ExerciseEquipment> subdivideScene(
    List<({ExerciseEquipment mesh, Vector3 scale})> items,
  ) {
    if (items.isEmpty) return const <ExerciseEquipment>[];

    var baseTotalVerts = 0;
    for (final item in items) {
      baseTotalVerts += item.mesh.vertexCount;
    }
    if (baseTotalVerts >= maxTotalVertices) {
      return [for (final item in items) item.mesh];
    }

    final steps = _backoffSequence(targetMaxEdgeLength);
    for (var stepIndex = 0; stepIndex < steps.length; stepIndex++) {
      final edgeLen = steps[stepIndex];
      final candidate = List<ExerciseEquipment?>.filled(items.length, null);
      var totalVerts = 0;
      var exceeded = false;

      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final sx = item.scale.x.abs() + 0.0;
        final sy = item.scale.y.abs() + 0.0;
        final sz = item.scale.z.abs() + 0.0;
        final remaining = maxTotalVertices - totalVerts;
        if (item.mesh.vertexCount > remaining) {
          exceeded = true;
          break;
        }
        final sub = _subdivideWithCache(
          item.mesh,
          sx: sx,
          sy: sy,
          sz: sz,
          maxEdgeLength: edgeLen,
          vertexCap: remaining,
        );
        if (sub == null || sub.vertexCount > remaining) {
          exceeded = true;
          break;
        }
        candidate[i] = sub;
        totalVerts += sub.vertexCount;
      }

      if (!exceeded) {
        final settled = [for (final mesh in candidate) mesh!];
        if (stepIndex == 0 || totalVerts >= maxTotalVertices) {
          return settled;
        }
        return _refineWithinBudget(
          items,
          settled,
          totalVerts: totalVerts,
          coarseEdge: edgeLen,
        );
      }
    }

    return [for (final item in items) item.mesh];
  }

  List<ExerciseEquipment> _refineWithinBudget(
    List<({ExerciseEquipment mesh, Vector3 scale})> items,
    List<ExerciseEquipment> result, {
    required int totalVerts,
    required double coarseEdge,
  }) {
    final maxEdges = <double>[
      for (var i = 0; i < items.length; i++)
        _meshMaxScaledEdge(
          result[i],
          items[i].scale.x.abs() + 0.0,
          items[i].scale.y.abs() + 0.0,
          items[i].scale.z.abs() + 0.0,
        ),
    ];
    final order = List<int>.generate(items.length, (i) => i)
      ..sort((a, b) => maxEdges[b].compareTo(maxEdges[a]));

    var usedVerts = totalVerts;
    for (final idx in order) {
      if (usedVerts >= maxTotalVertices) break;
      if (maxEdges[idx] <= targetMaxEdgeLength + 1e-4) continue;

      final item = items[idx];
      final sx = item.scale.x.abs() + 0.0;
      final sy = item.scale.y.abs() + 0.0;
      final sz = item.scale.z.abs() + 0.0;
      var itemBudget = result[idx].vertexCount + (maxTotalVertices - usedVerts);

      final atTarget = _subdivideWithCache(
        item.mesh,
        sx: sx,
        sy: sy,
        sz: sz,
        maxEdgeLength: targetMaxEdgeLength,
        vertexCap: itemBudget,
      );
      if (atTarget != null) {
        usedVerts += atTarget.vertexCount - result[idx].vertexCount;
        result[idx] = atTarget;
        continue;
      }

      var lo = targetMaxEdgeLength;
      var hi = math.min(coarseEdge, maxEdges[idx]);
      for (var iter = 0; iter < 4; iter++) {
        final mid = (lo + hi) * 0.5;
        final cand = _subdivideWithCache(
          item.mesh,
          sx: sx,
          sy: sy,
          sz: sz,
          maxEdgeLength: mid,
          vertexCap: itemBudget,
        );
        if (cand != null) {
          usedVerts += cand.vertexCount - result[idx].vertexCount;
          result[idx] = cand;
          itemBudget = cand.vertexCount + (maxTotalVertices - usedVerts);
          hi = mid;
        } else {
          lo = mid;
        }
      }
    }
    return result;
  }

  static double _meshMaxScaledEdge(
    ExerciseEquipment mesh,
    double sx,
    double sy,
    double sz,
  ) {
    final pos = mesh.positions;
    final idx = mesh.indices;
    var maxSq = 0.0;
    for (var i = 0; i + 2 < idx.length; i += 3) {
      final edgeSq =
          _triLongestEdgeSq(pos, idx[i], idx[i + 1], idx[i + 2], sx, sy, sz);
      if (edgeSq > maxSq) maxSq = edgeSq;
    }
    return math.sqrt(maxSq);
  }

  static List<double> _backoffSequence(double baseEdge) {
    // 0.08 -> 0.12 -> 0.16 -> 0.24 -> 0.36 -> 0.54 -> 0.81 -> ...
    final steps = <double>[baseEdge, baseEdge * 1.5, baseEdge * 2.0];
    var current = baseEdge * 2.0;
    for (var i = 0; i < 12; i++) {
      current *= 1.5;
      steps.add(current);
    }
    return steps;
  }

  ExerciseEquipment? _subdivideWithCache(
    ExerciseEquipment mesh, {
    required double sx,
    required double sy,
    required double sz,
    required double maxEdgeLength,
    required int vertexCap,
  }) {
    final key = _SubdivisionKey(mesh, sx, sy, sz, maxEdgeLength);
    final cached = _cache[key];
    if (cached != null) {
      return cached.vertexCount <= vertexCap ? cached : null;
    }

    final result = _subdivideMesh(
      mesh,
      sx: sx,
      sy: sy,
      sz: sz,
      maxEdgeLength: maxEdgeLength,
      vertexCap: vertexCap,
    );
    if (result != null) {
      _cache[key] = result;
    }
    return result;
  }

  static ExerciseEquipment? _subdivideMesh(
    ExerciseEquipment mesh, {
    required double sx,
    required double sy,
    required double sz,
    required double maxEdgeLength,
    required int vertexCap,
  }) {
    final srcIdx = mesh.indices;
    final srcPos = mesh.positions;
    final srcNrm = mesh.normals;
    final srcVertCount = mesh.vertexCount;
    if (srcIdx.length < 3 || srcVertCount == 0) return mesh;

    final maxEdgeSq = maxEdgeLength * maxEdgeLength;
    final groups = _resolveGroups(mesh);

    // Fast pre-check: avoid all allocations when every triangle already fits.
    var needsSubdivision = false;
    for (final group in groups) {
      for (var i = group.start; i + 2 < group.end; i += 3) {
        if (_triLongestEdgeSq(
              srcPos,
              srcIdx[i],
              srcIdx[i + 1],
              srcIdx[i + 2],
              sx,
              sy,
              sz,
            ) >
            maxEdgeSq) {
          needsSubdivision = true;
          break;
        }
      }
      if (needsSubdivision) break;
    }
    if (!needsSubdivision) return mesh;
    if (srcVertCount >= vertexCap) return null;

    final pos = <double>[for (var i = 0; i < srcVertCount * 3; i++) srcPos[i]];
    final nrm = <double>[for (var i = 0; i < srcVertCount * 3; i++) srcNrm[i]];
    var vertCount = srcVertCount;

    final newIndices = <int>[];
    final newCounts = <int>[];
    final stack = <int>[];

    for (final group in groups) {
      final groupOutStart = newIndices.length;
      // Per-group edge midpoint cache prevents vertex color bleed across groups.
      final edgeMidpoints = <int, int>{};

      int? getOrCreateMidpoint(int a, int b) {
        final minV = a < b ? a : b;
        final maxV = a < b ? b : a;
        final key = minV * 65536 + maxV;
        final existing = edgeMidpoints[key];
        if (existing != null) return existing;

        if (vertCount >= vertexCap) return null;
        final newIdx = vertCount++;
        final a3 = a * 3;
        final b3 = b * 3;
        pos
          ..add((pos[a3] + pos[b3]) * 0.5)
          ..add((pos[a3 + 1] + pos[b3 + 1]) * 0.5)
          ..add((pos[a3 + 2] + pos[b3 + 2]) * 0.5);

        final normal = _interpolateNormal(nrm, a3, b3);
        nrm
          ..add(normal.$1)
          ..add(normal.$2)
          ..add(normal.$3);

        edgeMidpoints[key] = newIdx;
        return newIdx;
      }

      // Push in reverse so DFS emits triangles in original group order.
      final triCount = (group.end - group.start) ~/ 3;
      for (var t = triCount - 1; t >= 0; t--) {
        final base = group.start + t * 3;
        stack
          ..add(srcIdx[base])
          ..add(srcIdx[base + 1])
          ..add(srcIdx[base + 2]);
      }

      while (stack.isNotEmpty) {
        final c = stack.removeLast();
        final b = stack.removeLast();
        final a = stack.removeLast();

        final abSq = _edgeLenSq(pos, a, b, sx, sy, sz);
        final bcSq = _edgeLenSq(pos, b, c, sx, sy, sz);
        final caSq = _edgeLenSq(pos, c, a, sx, sy, sz);

        final maxSq = math.max(abSq, math.max(bcSq, caSq));
        if (maxSq <= maxEdgeSq || !maxSq.isFinite) {
          newIndices
            ..add(a)
            ..add(b)
            ..add(c);
          continue;
        }

        if (abSq >= bcSq && abSq >= caSq) {
          final m = getOrCreateMidpoint(a, b);
          if (m == null) return null;
          stack
            ..add(m)
            ..add(b)
            ..add(c)
            ..add(a)
            ..add(m)
            ..add(c);
        } else if (bcSq >= caSq) {
          final m = getOrCreateMidpoint(b, c);
          if (m == null) return null;
          stack
            ..add(a)
            ..add(m)
            ..add(c)
            ..add(a)
            ..add(b)
            ..add(m);
        } else {
          final m = getOrCreateMidpoint(c, a);
          if (m == null) return null;
          stack
            ..add(m)
            ..add(b)
            ..add(c)
            ..add(a)
            ..add(b)
            ..add(m);
        }
      }

      if (group.inHeaderCounts) {
        newCounts.add(newIndices.length - groupOutStart);
      }
    }

    return ExerciseEquipment(
      header: EquipmentHeader(
        layout: mesh.header.layout,
        counts: List<int>.unmodifiable(
          mesh.header.counts.isEmpty ? const <int>[] : newCounts,
        ),
        colors: List<int>.unmodifiable(mesh.header.colors),
      ),
      positions: Float32List.fromList(pos),
      normals: Float32List.fromList(nrm),
      indices: Uint16List.fromList(newIndices),
    );
  }

  static List<({int start, int end, bool inHeaderCounts})> _resolveGroups(
    ExerciseEquipment mesh,
  ) {
    final idxLen = mesh.indices.length;
    final counts = mesh.header.counts;
    if (counts.isEmpty) {
      return [(start: 0, end: idxLen, inHeaderCounts: false)];
    }
    final groups = <({int start, int end, bool inHeaderCounts})>[];
    var cursor = 0;
    for (final count in counts) {
      final end = math.min<int>(cursor + math.max<int>(0, count), idxLen);
      groups.add((start: cursor, end: end, inHeaderCounts: true));
      cursor = end;
    }
    if (cursor < idxLen) {
      groups.add((start: cursor, end: idxLen, inHeaderCounts: false));
    }
    return groups;
  }

  static (double, double, double) _interpolateNormal(
    List<double> nrm,
    int a3,
    int b3,
  ) {
    var nx = nrm[a3] + nrm[b3];
    var ny = nrm[a3 + 1] + nrm[b3 + 1];
    var nz = nrm[a3 + 2] + nrm[b3 + 2];
    var lenSq = nx * nx + ny * ny + nz * nz;
    if (!(lenSq > 1e-12 && lenSq.isFinite)) {
      final aLenSq = nrm[a3] * nrm[a3] +
          nrm[a3 + 1] * nrm[a3 + 1] +
          nrm[a3 + 2] * nrm[a3 + 2];
      if (aLenSq > 1e-12 && aLenSq.isFinite) {
        nx = nrm[a3];
        ny = nrm[a3 + 1];
        nz = nrm[a3 + 2];
        lenSq = aLenSq;
      } else {
        final bLenSq = nrm[b3] * nrm[b3] +
            nrm[b3 + 1] * nrm[b3 + 1] +
            nrm[b3 + 2] * nrm[b3 + 2];
        if (bLenSq > 1e-12 && bLenSq.isFinite) {
          nx = nrm[b3];
          ny = nrm[b3 + 1];
          nz = nrm[b3 + 2];
          lenSq = bLenSq;
        } else {
          return (0.0, 1.0, 0.0);
        }
      }
    }
    final invLen = 1.0 / math.sqrt(lenSq);
    return (nx * invLen, ny * invLen, nz * invLen);
  }

  static double _triLongestEdgeSq(
    Float32List pos,
    int a,
    int b,
    int c,
    double sx,
    double sy,
    double sz,
  ) {
    final ab = _edgeLenSq(pos, a, b, sx, sy, sz);
    final bc = _edgeLenSq(pos, b, c, sx, sy, sz);
    final ca = _edgeLenSq(pos, c, a, sx, sy, sz);
    return math.max(ab, math.max(bc, ca));
  }

  static double _edgeLenSq(
    List<double> pos,
    int a,
    int b,
    double sx,
    double sy,
    double sz,
  ) {
    final a3 = a * 3;
    final b3 = b * 3;
    final dx = (pos[a3] - pos[b3]) * sx;
    final dy = (pos[a3 + 1] - pos[b3 + 1]) * sy;
    final dz = (pos[a3 + 2] - pos[b3 + 2]) * sz;
    return dx * dx + dy * dy + dz * dz;
  }
}
