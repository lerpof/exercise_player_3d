import 'dart:typed_data';

import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:flutter/foundation.dart';

/// Parsed metadata header from `equipment/<name>.json`.
@immutable
class EquipmentHeader {
  /// Creates an equipment header.
  const EquipmentHeader({
    required this.layout,
    required this.counts,
    required this.colors,
  });

  /// Binary payload layout map.
  final Map<String, ByteSlice> layout;

  /// Index counts per solid-colored sub-mesh group.
  final List<int> counts;

  /// 24-bit RGB colors (`0xRRGGBB`) per sub-mesh group.
  final List<int> colors;
}

/// A parsed 3D equipment mesh (`equipment/<name>.json` + `equipment/<name>.bin`).
class ExerciseEquipment {
  /// Creates an [ExerciseEquipment] mesh.
  const ExerciseEquipment({
    required this.header,
    required this.positions,
    required this.normals,
    required this.indices,
  });

  /// Equipment metadata header.
  final EquipmentHeader header;

  /// Flat `x, y, z` vertex positions in metres (`3 * vertexCount`).
  final Float32List positions;

  /// Flat `nx, ny, nz` vertex normals (`3 * vertexCount`).
  final Float32List normals;

  /// Triangle vertex indices (`3 * triangleCount`).
  final Uint16List indices;

  /// Number of vertices in the equipment mesh.
  int get vertexCount => positions.length ~/ 3;

  /// Number of triangles in the equipment mesh.
  int get triangleCount => indices.length ~/ 3;
}
