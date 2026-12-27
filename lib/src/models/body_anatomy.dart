import 'dart:math' as math;
import 'dart:typed_data';

/// Full-body mapping from canonical muscle names to rig triangle indices.
///
/// Each entry in [muscles] corresponds to a slice of [faces] whose length is
/// stored in [counts]. Boundary triangles shared by adjacent muscles appear in
/// each covering muscle's slice so every muscle retains a complete silhouette.
class BodyAnatomy {
  /// Creates a [BodyAnatomy] mapping for [rig].
  BodyAnatomy({
    required this.rig,
    required List<String> muscles,
    required List<int> counts,
    required this.faces,
  })  : muscles = List<String>.unmodifiable(muscles),
        counts = List<int>.unmodifiable(counts);

  /// Default standing rig name (for example `body-palm-flat-male`).
  final String rig;

  /// Unmodifiable list of canonical muscle names matching `ExerciseMuscle.name`.
  final List<String> muscles;

  /// Unmodifiable triangle counts per muscle (`counts.length == muscles.length`).
  final List<int> counts;

  /// Concatenated rig triangle indices (`0 .. rig.triangleCount - 1`).
  final Uint16List faces;

  late final Map<String, int> _muscleIndexByName = {
    for (var i = 0; i < muscles.length; i++) muscles[i]: i,
  };

  late final Int32List _muscleOffsets = _buildMuscleOffsets();

  late final _TriangleMuscleLookup _triangleLookup =
      _TriangleMuscleLookup.build(counts, faces);

  /// Returns the index of [name] in [muscles], or `-1` if absent.
  int indexOfMuscle(String name) => _muscleIndexByName[name] ?? -1;

  /// Returns whether [name] is present in [muscles].
  bool containsMuscle(String name) => _muscleIndexByName.containsKey(name);

  /// Returns a zero-copy unmodifiable view of rig triangle indices for [name].
  ///
  /// Returns an empty [Uint16List] when [name] is absent or has zero faces.
  Uint16List facesForMuscle(String name) {
    final index = indexOfMuscle(name);
    if (index < 0 || index + 1 >= _muscleOffsets.length) {
      return Uint16List(0);
    }
    final start = _muscleOffsets[index];
    final end = _muscleOffsets[index + 1];
    if (start >= end || start >= faces.length) {
      return Uint16List(0);
    }
    return Uint16List.sublistView(faces, start, end).asUnmodifiableView();
  }

  /// Returns the muscle indices in [muscles] covering [triangleIndex].
  ///
  /// Preserves overlapping boundary muscles in canonical [muscles] order for
  /// `O(1)` hit-testing. Returns an empty list for unmapped, negative, or
  /// out-of-range triangle indices.
  List<int> musclesForTriangle(int triangleIndex) =>
      _triangleLookup.musclesFor(triangleIndex);

  Int32List _buildMuscleOffsets() {
    final offsets = Int32List(counts.length + 1);
    var cursor = 0;
    for (var i = 0; i < counts.length; i++) {
      final count = counts[i];
      if (count > 0) {
        cursor = math.min(cursor + count, faces.length);
      }
      offsets[i + 1] = cursor;
    }
    return offsets;
  }
}

class _TriangleMuscleLookup {
  const _TriangleMuscleLookup({
    required this.maxTriangleIndex,
    required this.offsets,
    required this.muscles,
  });

  factory _TriangleMuscleLookup.build(List<int> counts, Uint16List faces) {
    if (faces.isEmpty || counts.isEmpty) {
      return _TriangleMuscleLookup(
        maxTriangleIndex: -1,
        offsets: Int32List(0),
        muscles: Int32List(0),
      );
    }

    var maxTri = -1;
    var mappedCount = 0;
    var groupStart = 0;
    for (var m = 0; m < counts.length && groupStart < faces.length; m++) {
      final count = counts[m];
      if (count <= 0) continue;
      final groupEnd = math.min(groupStart + count, faces.length);
      for (var i = groupStart; i < groupEnd; i++) {
        final tri = faces[i];
        if (tri > maxTri) maxTri = tri;
        mappedCount++;
      }
      groupStart = groupEnd;
    }

    if (maxTri < 0 || mappedCount == 0) {
      return _TriangleMuscleLookup(
        maxTriangleIndex: -1,
        offsets: Int32List(0),
        muscles: Int32List(0),
      );
    }

    final offsets = Int32List(maxTri + 2);
    groupStart = 0;
    for (var m = 0; m < counts.length && groupStart < faces.length; m++) {
      final count = counts[m];
      if (count <= 0) continue;
      final groupEnd = math.min(groupStart + count, faces.length);
      for (var i = groupStart; i < groupEnd; i++) {
        offsets[faces[i] + 1]++;
      }
      groupStart = groupEnd;
    }
    for (var i = 1; i < offsets.length; i++) {
      offsets[i] += offsets[i - 1];
    }

    final cursor = Int32List.fromList(offsets);
    final muscles = Int32List(mappedCount);
    groupStart = 0;
    for (var m = 0; m < counts.length && groupStart < faces.length; m++) {
      final count = counts[m];
      if (count <= 0) continue;
      final groupEnd = math.min(groupStart + count, faces.length);
      for (var i = groupStart; i < groupEnd; i++) {
        final tri = faces[i];
        muscles[cursor[tri]++] = m;
      }
      groupStart = groupEnd;
    }

    return _TriangleMuscleLookup(
      maxTriangleIndex: maxTri,
      offsets: offsets,
      muscles: muscles,
    );
  }

  final int maxTriangleIndex;
  final Int32List offsets;
  final Int32List muscles;

  List<int> musclesFor(int triangleIndex) {
    if (triangleIndex < 0 || triangleIndex > maxTriangleIndex) {
      return const <int>[];
    }
    final start = offsets[triangleIndex];
    final end = offsets[triangleIndex + 1];
    if (start >= end) {
      return const <int>[];
    }
    return Int32List.sublistView(muscles, start, end).asUnmodifiableView();
  }
}
