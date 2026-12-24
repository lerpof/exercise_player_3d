import 'dart:math' as math;
import 'dart:typed_data';

import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:exercise_player_3d/src/models/exercise_equipment.dart';
import 'package:vector_math/vector_math_64.dart';

/// Rigid world-space transform (position, rotation, scale) for equipment and procedural parts.
class EquipmentTransform {
  /// Creates an identity [EquipmentTransform].
  EquipmentTransform({
    Vector3? position,
    Quaternion? rotation,
    Vector3? scale,
    this.visible = true,
  })  : position = position ?? Vector3.zero(),
        rotation = rotation ?? Quaternion.identity(),
        scale = scale ?? Vector3(1, 1, 1);

  /// World-space translation in metres.
  final Vector3 position;

  /// World-space unit orientation quaternion.
  final Quaternion rotation;

  /// Non-uniform local scale.
  final Vector3 scale;

  /// Whether this piece should be rendered.
  bool visible;

  /// Sets [position] and [rotation] from 7 packed floats `(x, y, z, qx, qy, qz, qw)`.
  void setFromPose7(List<double> values, [int offset = 0]) {
    position.setValues(values[offset], values[offset + 1], values[offset + 2]);
    rotation
      ..setValues(
        values[offset + 3],
        values[offset + 4],
        values[offset + 5],
        values[offset + 6],
      )
      ..normalize();
  }

  /// Stretches a unit-height (`y in [-0.5, 0.5]`) primitive between two endpoints
  /// `(x0, y0, z0, x1, y1, z1)` packed at [offset] in [ends].
  void stretchBetween(List<double> ends, int offset) {
    final dx = ends[offset + 3] - ends[offset];
    final dy = ends[offset + 4] - ends[offset + 1];
    final dz = ends[offset + 5] - ends[offset + 2];
    final len = math.sqrt(dx * dx + dy * dy + dz * dz);
    visible = len > 1e-4;
    if (!visible) return;

    position.setValues(
      (ends[offset] + ends[offset + 3]) * 0.5,
      (ends[offset + 1] + ends[offset + 4]) * 0.5,
      (ends[offset + 2] + ends[offset + 5]) * 0.5,
    );
    scale.y = len;
    _setRotationFromUp(dx / len, dy / len, dz / len);
  }

  /// Sets [rotation] to the shortest rotation aligning `(0, 1, 0)` with `(ux, uy, uz)`.
  void _setRotationFromUp(double ux, double uy, double uz) {
    if (uy < -0.999999) {
      rotation.setValues(1, 0, 0, 0);
      return;
    }
    if (uy > 0.999999) {
      rotation.setValues(0, 0, 0, 1);
      return;
    }
    // cross((0,1,0), u) = (uz, 0, -ux), w = 1 + dot((0,1,0), u) = 1 + uy
    rotation
      ..setValues(uz, 0, -ux, 1.0 + uy)
      ..normalize();
  }
}

/// Generates unit-sized procedural [ExerciseEquipment] meshes for [ClipPartShape].
abstract final class PrimitiveMeshFactory {
  /// Builds a mesh for [shape] with 24-bit [color].
  static ExerciseEquipment build(ClipPartShape shape, int color) {
    return switch (shape) {
      ClipPartShape.cylinder => cylinder(color: color),
      ClipPartShape.box => box(color: color),
      ClipPartShape.ball => ball(color: color),
    };
  }

  /// Unit cylinder of height `1` (`y in [-0.5, 0.5]`) and diameter `1` (`radius 0.5`).
  static ExerciseEquipment cylinder({int segments = 16, int color = 0x808080}) {
    final pos = <double>[];
    final norm = <double>[];
    final idx = <int>[];

    // Side ring vertices
    for (var i = 0; i < segments; i++) {
      final a = (i / segments) * 2 * math.pi;
      final cx = math.cos(a);
      final cz = math.sin(a);
      pos.addAll([cx * 0.5, -0.5, cz * 0.5, cx * 0.5, 0.5, cz * 0.5]);
      norm.addAll([cx, 0, cz, cx, 0, cz]);
    }
    for (var i = 0; i < segments; i++) {
      final next = (i + 1) % segments;
      final b0 = i * 2;
      final t0 = b0 + 1;
      final b1 = next * 2;
      final t1 = b1 + 1;
      idx.addAll([b0, b1, t1, b0, t1, t0]);
    }

    return _pack(pos, norm, idx, color);
  }

  /// Unit box spanning `[-0.5, 0.5]` on all axes.
  static ExerciseEquipment box({int color = 0x808080}) {
    const faces = <List<double>>[
      // +Z
      [0, 0, 1, -0.5, -0.5, 0.5, 0.5, -0.5, 0.5, 0.5, 0.5, 0.5, -0.5, 0.5, 0.5],
      // -Z
      [
        0,
        0,
        -1,
        0.5,
        -0.5,
        -0.5,
        -0.5,
        -0.5,
        -0.5,
        -0.5,
        0.5,
        -0.5,
        0.5,
        0.5,
        -0.5,
      ],
      // +X
      [1, 0, 0, 0.5, -0.5, 0.5, 0.5, -0.5, -0.5, 0.5, 0.5, -0.5, 0.5, 0.5, 0.5],
      // -X
      [
        -1,
        0,
        0,
        -0.5,
        -0.5,
        -0.5,
        -0.5,
        -0.5,
        0.5,
        -0.5,
        0.5,
        0.5,
        -0.5,
        0.5,
        -0.5,
      ],
      // +Y
      [0, 1, 0, -0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, -0.5, -0.5, 0.5, -0.5],
      // -Y
      [
        0,
        -1,
        0,
        -0.5,
        -0.5,
        -0.5,
        0.5,
        -0.5,
        -0.5,
        0.5,
        -0.5,
        0.5,
        -0.5,
        -0.5,
        0.5,
      ],
    ];
    final pos = <double>[];
    final norm = <double>[];
    final idx = <int>[];
    for (var f = 0; f < faces.length; f++) {
      final d = faces[f];
      final base = f * 4;
      for (var v = 0; v < 4; v++) {
        norm.addAll([d[0], d[1], d[2]]);
        pos.addAll([d[3 + v * 3], d[4 + v * 3], d[5 + v * 3]]);
      }
      idx.addAll([base, base + 1, base + 2, base, base + 2, base + 3]);
    }
    return _pack(pos, norm, idx, color);
  }

  /// Unit sphere of diameter `1` (`radius 0.5`).
  static ExerciseEquipment ball({
    int slices = 16,
    int stacks = 10,
    int color = 0x808080,
  }) {
    final pos = <double>[];
    final norm = <double>[];
    final idx = <int>[];

    for (var y = 0; y <= stacks; y++) {
      final v = y / stacks;
      final phi = v * math.pi;
      final sinPhi = math.sin(phi);
      final cosPhi = math.cos(phi);
      for (var x = 0; x <= slices; x++) {
        final u = x / slices;
        final theta = u * 2 * math.pi;
        final nx = sinPhi * math.cos(theta);
        final ny = cosPhi;
        final nz = sinPhi * math.sin(theta);
        pos.addAll([nx * 0.5, ny * 0.5, nz * 0.5]);
        norm.addAll([nx, ny, nz]);
      }
    }

    final stride = slices + 1;
    for (var y = 0; y < stacks; y++) {
      for (var x = 0; x < slices; x++) {
        final a = y * stride + x;
        final b = a + stride;
        idx.addAll([a, b, a + 1, a + 1, b, b + 1]);
      }
    }

    return _pack(pos, norm, idx, color);
  }

  static ExerciseEquipment _pack(
    List<double> pos,
    List<double> norm,
    List<int> idx,
    int color,
  ) {
    final positions = Float32List.fromList(pos);
    final normals = Float32List.fromList(norm);
    final indices = Uint16List.fromList(idx);
    return ExerciseEquipment(
      header: EquipmentHeader(
        layout: const {},
        counts: [indices.length],
        colors: [color],
      ),
      positions: positions,
      normals: normals,
      indices: indices,
    );
  }
}
