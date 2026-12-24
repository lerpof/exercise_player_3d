import 'dart:typed_data';

import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:flutter/foundation.dart';

/// Parsed metadata header from `rigs/<name>.json`.
@immutable
class RigHeader {
  /// Creates a rig header.
  const RigHeader({
    required this.layout,
    required this.joints,
    required this.counts,
    required this.colors,
  });

  /// Binary payload layout map.
  final Map<String, ByteSlice> layout;

  /// Ordered joint names (matching the 3×4 joint matrices in clip paths).
  final List<String> joints;

  /// Triangle index counts per material group.
  final List<int> counts;

  /// 24-bit RGB colors (`0xRRGGBB`) per material group.
  final List<int> colors;
}

/// A parsed shared body rig (`rigs/<name>.json` + `rigs/<name>.bin`).
class ExerciseRig {
  /// Creates an [ExerciseRig].
  const ExerciseRig({
    required this.header,
    required this.weld,
    required this.uv,
    required this.indices,
    required this.spans,
    required this.bones,
    required this.bind,
    this.sha256Hash,
  });

  /// Rig metadata header.
  final RigHeader header;

  /// Maps each drawn vertex (`0..drawnVertexCount-1`) to its seamless skin vertex.
  final Uint16List weld;

  /// Normalized texture coordinates (`2 * drawnVertexCount`, `0..65535`, top-left origin).
  final Uint16List uv;

  /// Triangle indices into drawn vertices (`3 * triangleCount`).
  final Uint16List indices;

  /// Number of bone weights per seamless skin vertex (`skinVertexCount`).
  final Uint8List spans;

  /// Flat array of joint indices for each bone weight.
  final Uint8List bones;

  /// Flat array of `4 * bones.length` floats: `(px*w, py*w, pz*w, w)` in joint space.
  final Float32List bind;

  /// Optional lowercase hex SHA-256 digest of the source `.bin` file.
  final String? sha256Hash;

  /// Number of UV-split drawn vertices.
  int get drawnVertexCount => weld.length;

  /// Number of seamless skin vertices.
  int get skinVertexCount => spans.length;

  /// Number of triangles in the body mesh.
  int get triangleCount => indices.length ~/ 3;

  /// Number of skeleton joints.
  int get jointCount => header.joints.length;
}
