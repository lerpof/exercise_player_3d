import 'dart:math' as math;
import 'dart:typed_data';

import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:exercise_player_3d/src/models/exercise_rig.dart';
import 'package:vector_math/vector_math_64.dart';

class _Joint {
  _Joint({
    required this.name,
    required this.pivot,
    required this.rest,
    required this.origin,
  });

  final String name;
  Vector3? pivot;
  final Quaternion rest;
  final Vector3 origin;
}

class _Path {
  _Path({
    required this.samples,
    required this.keys,
    required this.bar,
    required this.parts,
    required this.rigid,
  });

  final Float32List samples;
  final int keys;
  final Float32List? bar;
  final Float32List? parts;
  final Float32List? rigid;
}

/// Pure Dart 3D skeletal pose solver and dual-quaternion / linear-blend skinning engine.
///
/// Mirrors the reference `skin.ts` / `Skin.kt` math:
/// - Pivot-based SLERP blending for arms, forearms, hands, and prop joints.
/// - Dual-quaternion skinning (DQS) for multi-bone shoulder/elbow/arm vertices.
/// - Linear matrix blend skinning (LBS) for the rest of the body.
/// - Per-frame smooth vertex normal recomputation.
class SkinningEngine {
  /// Creates a [SkinningEngine] for [clip] bound to [rig].
  SkinningEngine({
    required this.clip,
    required this.rig,
  }) {
    final h = clip.header;
    final names = rig.header.joints;
    final n = names.length;
    _initRigRest(h.rig);

    final propJointList = <int>[];
    for (final name in h.propJoints) {
      final idx = names.indexOf(name);
      if (idx < 0) {
        throw FormatException('Unknown propJoint "$name" in rig "${h.rig}"');
      }
      _joints[idx].pivot ??= Vector3.zero();
      propJointList.add(idx);
    }
    propJoints = List<int>.unmodifiable(propJointList);

    _depth = clip.depth;
    frames = _depth.length;

    for (final entry in h.timings.entries) {
      _timings[entry.key] = clip.float32Section(entry.value);
    }

    final movingParts = h.parts.where((p) => p.isMoving).length;
    ends = Float32List(movingParts * 6);
    places = Float32List(h.rigid.length * 7);

    for (final entry in h.paths.entries) {
      final mode = entry.key;
      final key = entry.value;
      final samples = clip.float32Section(key);
      final stride = 12 * n;
      if (stride == 0 || samples.length % stride != 0) {
        throw FormatException('Damaged path "$key"');
      }
      final keys = samples.length ~/ stride;
      if (keys < 2) {
        throw FormatException('Path "$key" must have at least 2 keyframes');
      }
      _paths[mode] = _Path(
        samples: samples,
        keys: keys,
        bar: (h.prop != null &&
                h.propJoints.isEmpty &&
                clip.hasSection('${key}Bar'))
            ? clip.float32Section('${key}Bar')
            : null,
        parts: (movingParts > 0 && clip.hasSection('${key}Parts'))
            ? clip.float32Section('${key}Parts')
            : null,
        rigid: (h.rigid.isNotEmpty && clip.hasSection('${key}Rigid'))
            ? clip.float32Section('${key}Rigid')
            : null,
      );
    }

    for (final mode in h.offsets) {
      final rampKey = '${mode}Ramp';
      final middle = clip.hasSection(rampKey)
          ? clip.float32Section(rampKey)
          : Float32List(0);
      final end = clip.float32Section(mode);
      final ramp = Float32List(end.length + middle.length + end.length)
        ..setRange(end.length, end.length + middle.length, middle)
        ..setRange(
          end.length + middle.length,
          end.length * 2 + middle.length,
          end,
        );
      _ramps[mode] = ramp;
    }

    // Reorder drawn triangles so rest-of-body comes first, followed by muscle groups.
    final source = rig.indices;
    final faces = clip.faces;
    if (faces != null && faces.isNotEmpty) {
      final used = Uint8List(source.length ~/ 3);
      for (var i = 0; i < faces.length; i++) {
        final f = faces[i];
        if (f < used.length) used[f] = 1;
      }
      final order = <int>[];
      for (var f = 0; f < used.length; f++) {
        if (used[f] == 0) order.add(f);
      }
      for (var i = 0; i < faces.length; i++) {
        order.add(faces[i]);
      }
      indices = Uint16List(order.length * 3);
      for (var i = 0; i < order.length; i++) {
        final f3 = order[i] * 3;
        final dst = i * 3;
        indices[dst] = source[f3];
        indices[dst + 1] = source[f3 + 1];
        indices[dst + 2] = source[f3 + 2];
      }
    } else {
      indices = Uint16List.fromList(source);
    }

    _buildTriangles();
  }

  /// Creates a standing anatomical rest-pose [SkinningEngine] for [rig]
  /// without requiring an animation clip.
  SkinningEngine.restPose({
    required this.rig,
    required String rigName,
    List<ClipShadow> shadows = const [
      ClipShadow(x: 0, z: 0, radius: 0.38, opacity: 0.16),
    ],
  }) : clip = _syntheticRestClip(
          rig: rig,
          rigName: rigName,
          shadows: shadows,
        ) {
    _initRigRest(rigName);
    propJoints = const [];
    _depth = Float32List(0);
    frames = 0;
    ends = Float32List(0);
    places = Float32List(0);
    points.setRange(0, _rest.length, _rest);
    indices = Uint16List.fromList(rig.indices);
    _buildTriangles();
    _shade();
  }

  /// Source exercise clip.
  final ExerciseClip clip;

  /// Source shared body rig.
  final ExerciseRig rig;

  /// Number of frames in [clip].
  late final int frames;

  /// Seamless skin vertex positions (`3 * skinVertexCount`, in metres).
  late final Float32List points;

  /// Unmodifiable view of rest-pose seamless skin vertex positions
  /// (`3 * skinVertexCount`, in metres).
  late final Float32List restPoints = _rest.asUnmodifiableView();

  /// Seamless skin unit vertex normals (`3 * skinVertexCount`).
  late final Float32List normals;

  /// Drawn-vertex to seamless-skin-vertex mapping (`drawnVertexCount`).
  late final Uint16List weld;

  /// Drawn triangle indices ordered by muscle group (`clip.header.counts`).
  late final Uint16List indices;

  /// Seamless skin triangle indices matching [indices].
  late final Uint16List triangles;

  /// Number of bone weights per seamless skin vertex.
  late final Uint8List spans;

  /// Current world position of a bar prop (when `prop` is set without `propJoints`).
  final Vector3 bar = Vector3.zero();

  /// Both endpoints `(x0, y0, z0, x1, y1, z1)` of each moving procedural part.
  late final Float32List ends;

  /// `(x, y, z, qx, qy, qz, qw)` transforms of each moving rigid equipment part.
  late final Float32List places;

  /// Joint indices holding `prop` when `propJoints` is non-empty.
  late final List<int> propJoints;

  late final Float32List _depth;
  final Map<String, Float32List> _timings = {};
  final Map<String, _Path> _paths = {};
  final Map<String, Float32List> _ramps = {};
  late final List<_Joint> _joints;
  late final Float64List _now;
  late final Uint8List _bones;
  late final Float32List _bind;
  late final Uint8List _arm;
  late final Float32List _rest;
  late final Float64List _real;
  late final Float64List _dual;

  // Scratch buffers to avoid per-frame allocations.
  final Float64List _scratch = Float64List(12);
  final Matrix3 _rotMat = Matrix3.zero();
  final Quaternion _qa = Quaternion.identity();
  final Quaternion _qb = Quaternion.identity();
  final Vector3 _va = Vector3.zero();
  final Vector3 _vb = Vector3.zero();

  /// Mistake/form modes available in this clip besides `'good'`.
  List<String> get modes {
    final h = clip.header;
    final set = <String>{
      ...h.paths.keys,
      ...h.offsets,
      ...h.timings.keys,
    }..remove('good');
    return set.toList();
  }

  /// Whether a `'tempo'` mistake plays the `'good'` form at double speed.
  bool get rushes =>
      _paths.containsKey('tempo') && !_timings.containsKey('tempo');

  /// Evaluates the skeleton, skin vertices, normals, bar, parts, and rigid
  /// equipment transforms for [frame] with form blend [weights].
  void pose(int frame, {Map<String, double> weights = const {'good': 1.0}}) {
    if (frames == 0) return;
    final clampedFrame = frame.clamp(0, frames - 1);
    final n = _joints.length;
    _now.fillRange(0, _now.length, 0);
    ends.fillRange(0, ends.length, 0);
    places.fillRange(0, places.length, 0);
    bar.setZero();

    var total = 0.0;
    for (final entry in weights.entries) {
      final mode = entry.key;
      final weight = entry.value;
      if (!(weight > 0)) continue;

      final path = _paths[mode] ?? _paths['good'];
      if (path == null) continue;

      final depthVal = _depthAt(mode, clampedFrame, weights);
      final x =
          (depthVal * (path.keys - 1)).clamp(0.0, (path.keys - 1).toDouble());
      final key = math.min(x.floor(), path.keys - 2);
      final t = x - key;

      for (var i = 0; i < n; i++) {
        final a = 12 * (n * key + i);
        final b = a + 12 * n;
        final k = 12 * i;
        final pivot = _joints[i].pivot;
        if (pivot != null && total == 0.0) {
          _blend(path.samples, a, path.samples, b, t, pivot, _now, k);
        } else if (pivot != null) {
          _blend(path.samples, a, path.samples, b, t, pivot, _scratch, 0);
          _blend(
            _now,
            k,
            _scratch,
            0,
            weight / (total + weight),
            pivot,
            _now,
            k,
          );
        } else {
          for (var c = 0; c < 12; c++) {
            final av = path.samples[a + c];
            _now[k + c] += weight * (av + t * (path.samples[b + c] - av));
          }
        }
      }

      total += weight;

      final pathBar = path.bar;
      if (pathBar != null) {
        final b0 = 3 * key;
        final b1 = b0 + 3;
        bar
          ..x += weight * (pathBar[b0] + t * (pathBar[b1] - pathBar[b0]))
          ..y += weight *
              (pathBar[b0 + 1] + t * (pathBar[b1 + 1] - pathBar[b0 + 1]))
          ..z += weight *
              (pathBar[b0 + 2] + t * (pathBar[b1 + 2] - pathBar[b0 + 2]));
      }

      final pathParts = path.parts;
      if (pathParts != null && ends.isNotEmpty) {
        final start = ends.length * key;
        for (var c = 0; c < ends.length; c++) {
          final av = pathParts[start + c];
          ends[c] +=
              weight * (av + t * (pathParts[start + ends.length + c] - av));
        }
      }

      final pathRigid = path.rigid;
      if (pathRigid != null && places.isNotEmpty) {
        final start = places.length * key;
        for (var c = 0; c < places.length; c++) {
          final av = pathRigid[start + c];
          places[c] +=
              weight * (av + t * (pathRigid[start + places.length + c] - av));
        }
      }

      final ramp = _ramps[mode];
      if (ramp != null) {
        final size = 12 * n;
        final stepsCount = ramp.length ~/ size;
        if (stepsCount >= 2) {
          final progress = (weight * (stepsCount - 1))
              .clamp(0.0, (stepsCount - 1).toDouble());
          final step = math.min(progress.floor(), stepsCount - 2);
          final frac = progress - step;
          final baseA = step * size;
          final baseB = (step + 1) * size;
          for (var c = 0; c < size; c++) {
            final av = ramp[baseA + c];
            _now[c] += av + frac * (ramp[baseB + c] - av);
          }
        }
      }
    }

    _bend();
    _shade();
  }

  /// Writes the world [position] and [rotation] of [jointIndex] (e.g. a hand holding a prop).
  void hold(int jointIndex, Vector3 position, Quaternion rotation) {
    final k = 12 * jointIndex;
    position.setValues(_now[k + 3], _now[k + 7], _now[k + 11]);
    _extractRotation(_now, k, rotation);
  }

  double _depthAt(String mode, int frame, Map<String, double> weights) {
    final value = (_timings[mode] ?? _depth)[frame];
    final switchKey = clip.header.overheadSwitch;
    if (switchKey == null) return value;
    final amount = weights[switchKey] ?? 0;
    if (amount <= 0.0 || amount >= 1.0) return value;
    final t = math.min(1, math.min(amount, 1.0 - amount) / 0.29);
    return value * (1.0 - t * t * (3.0 - 2.0 * t));
  }

  void _bend() {
    final n = _joints.length;
    for (var i = 0; i < n; i++) {
      final k = 12 * i;
      _extractRotation(_now, k, _qa);
      _qb
        ..setFrom(_joints[i].rest)
        ..conjugate();
      _qa.setFrom(_qa * _qb);

      _vb.setFrom(_joints[i].origin);
      _rotateVector(_qa, _vb);
      _va
        ..setValues(_now[k + 3], _now[k + 7], _now[k + 11])
        ..sub(_vb);

      final r4 = 4 * i;
      _real[r4] = _qa.x;
      _real[r4 + 1] = _qa.y;
      _real[r4 + 2] = _qa.z;
      _real[r4 + 3] = _qa.w;

      // dual = 0.5 * (t, 0) * real
      _qb.setValues(_va.x * 0.5, _va.y * 0.5, _va.z * 0.5, 0);
      _qb.setFrom(_qb * _qa);
      _dual[r4] = _qb.x;
      _dual[r4 + 1] = _qb.y;
      _dual[r4 + 2] = _qb.z;
      _dual[r4 + 3] = _qb.w;
    }

    var c = 0;
    final vertCount = spans.length;
    for (var i = 0; i < vertCount; i++) {
      final end = c + spans[i];
      var x = 0.0;
      var y = 0.0;
      var z = 0.0;
      if (_arm[i] == 1) {
        // Dual-quaternion skinning preserves volume at shoulders and elbows.
        var rx = 0.0;
        var ry = 0.0;
        var rz = 0.0;
        var rw = 0.0;
        var dx = 0.0;
        var dy = 0.0;
        var dz = 0.0;
        var dw = 0.0;
        for (; c < end; c++) {
          final b = 4 * _bones[c];
          var w = _bind[4 * c + 3];
          if (rx * _real[b] +
                  ry * _real[b + 1] +
                  rz * _real[b + 2] +
                  rw * _real[b + 3] <
              0) {
            w = -w;
          }
          rx += w * _real[b];
          ry += w * _real[b + 1];
          rz += w * _real[b + 2];
          rw += w * _real[b + 3];
          dx += w * _dual[b];
          dy += w * _dual[b + 1];
          dz += w * _dual[b + 2];
          dw += w * _dual[b + 3];
        }
        final len = math.sqrt(rx * rx + ry * ry + rz * rz + rw * rw);
        final inv = len > 1e-12 ? 1.0 / len : 1.0;
        final qx = rx * inv;
        final qy = ry * inv;
        final qz = rz * inv;
        final qw = rw * inv;
        final ddx = dx * inv;
        final ddy = dy * inv;
        final ddz = dz * inv;
        final ddw = dw * inv;

        final p3 = 3 * i;
        final vx = _rest[p3];
        final vy = _rest[p3 + 1];
        final vz = _rest[p3 + 2];
        // Rotate rest by q: v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v)
        final tx = qy * vz - qz * vy + qw * vx;
        final ty = qz * vx - qx * vz + qw * vy;
        final tz = qx * vy - qy * vx + qw * vz;
        final rpx = vx + 2.0 * (qy * tz - qz * ty);
        final rpy = vy + 2.0 * (qz * tx - qx * tz);
        final rpz = vz + 2.0 * (qx * ty - qy * tx);

        // Translation = 2 * (d * conj(q)).xyz = 2 * (qw*d.xyz - dw*q.xyz + cross(q.xyz, d.xyz))
        x = rpx + 2.0 * (qw * ddx - ddw * qx + (qy * ddz - qz * ddy));
        y = rpy + 2.0 * (qw * ddy - ddw * qy + (qz * ddx - qx * ddz));
        z = rpz + 2.0 * (qw * ddz - ddw * qz + (qx * ddy - qy * ddx));
      } else {
        for (; c < end; c++) {
          final k = 12 * _bones[c];
          final b4 = 4 * c;
          final bx = _bind[b4];
          final by = _bind[b4 + 1];
          final bz = _bind[b4 + 2];
          final w = _bind[b4 + 3];
          x += _now[k] * bx +
              _now[k + 1] * by +
              _now[k + 2] * bz +
              _now[k + 3] * w;
          y += _now[k + 4] * bx +
              _now[k + 5] * by +
              _now[k + 6] * bz +
              _now[k + 7] * w;
          z += _now[k + 8] * bx +
              _now[k + 9] * by +
              _now[k + 10] * bz +
              _now[k + 11] * w;
        }
      }
      final p3 = 3 * i;
      points[p3] = x;
      points[p3 + 1] = y;
      points[p3 + 2] = z;
    }
  }

  void _shade() {
    normals.fillRange(0, normals.length, 0);
    final p = points;
    final n = normals;
    final tris = triangles;
    for (var i = 0; i < tris.length; i += 3) {
      final a = 3 * tris[i];
      final b = 3 * tris[i + 1];
      final c = 3 * tris[i + 2];
      final ux = p[b] - p[a];
      final uy = p[b + 1] - p[a + 1];
      final uz = p[b + 2] - p[a + 2];
      final vx = p[c] - p[a];
      final vy = p[c + 1] - p[a + 1];
      final vz = p[c + 2] - p[a + 2];
      final nx = uy * vz - uz * vy;
      final ny = uz * vx - ux * vz;
      final nz = ux * vy - uy * vx;
      n[a] += nx;
      n[a + 1] += ny;
      n[a + 2] += nz;
      n[b] += nx;
      n[b + 1] += ny;
      n[b + 2] += nz;
      n[c] += nx;
      n[c + 1] += ny;
      n[c + 2] += nz;
    }
    for (var i = 0; i < n.length; i += 3) {
      final nx = n[i];
      final ny = n[i + 1];
      final nz = n[i + 2];
      final len = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (len > 1e-12) {
        final inv = 1.0 / len;
        n[i] = nx * inv;
        n[i + 1] = ny * inv;
        n[i + 2] = nz * inv;
      }
    }
  }

  void _extractRotation(List<double> m, int k, Quaternion out) {
    // Row-major 3x4 -> Matrix3 (column-major storage in vector_math).
    _rotMat.setValues(
      m[k],
      m[k + 4],
      m[k + 8],
      m[k + 1],
      m[k + 5],
      m[k + 9],
      m[k + 2],
      m[k + 6],
      m[k + 10],
    );
    out
      ..setFromRotation(_rotMat)
      ..normalize();
  }

  void _applyMat3x4(List<double> m, int k, Vector3 p, Vector3 out) {
    out.setValues(
      m[k] * p.x + m[k + 1] * p.y + m[k + 2] * p.z + m[k + 3],
      m[k + 4] * p.x + m[k + 5] * p.y + m[k + 6] * p.z + m[k + 7],
      m[k + 8] * p.x + m[k + 9] * p.y + m[k + 10] * p.z + m[k + 11],
    );
  }

  void _blend(
    List<double> a,
    int i,
    List<double> b,
    int j,
    double t,
    Vector3 pivot,
    Float64List out,
    int k,
  ) {
    if (t <= 0.0 || t >= 1.0) {
      final src = t <= 0.0 ? a : b;
      final at = t <= 0.0 ? i : j;
      for (var c = 0; c < 12; c++) {
        out[k + c] = src[at + c];
      }
      return;
    }
    _extractRotation(a, i, _qa);
    _extractRotation(b, j, _qb);
    _applyMat3x4(a, i, pivot, _va);
    _applyMat3x4(b, j, pivot, _vb);

    _slerpInPlace(_qa, _qb, t);
    _va
      ..x = _va.x + (_vb.x - _va.x) * t
      ..y = _va.y + (_vb.y - _va.y) * t
      ..z = _va.z + (_vb.z - _va.z) * t;
    _vb.setFrom(pivot);
    _rotateVector(_qa, _vb);
    _va.sub(_vb);

    final rot = _qa.asRotationMatrix();
    // rot.entry(row, col)
    out[k + 0] = rot.entry(0, 0);
    out[k + 1] = rot.entry(0, 1);
    out[k + 2] = rot.entry(0, 2);
    out[k + 3] = _va.x;
    out[k + 4] = rot.entry(1, 0);
    out[k + 5] = rot.entry(1, 1);
    out[k + 6] = rot.entry(1, 2);
    out[k + 7] = _va.y;
    out[k + 8] = rot.entry(2, 0);
    out[k + 9] = rot.entry(2, 1);
    out[k + 10] = rot.entry(2, 2);
    out[k + 11] = _va.z;
  }

  // vector_math's Quaternion.rotate computes conj(q) * v * q (inverse); use forward q * v * conj(q).
  static void _rotateVector(Quaternion q, Vector3 v) {
    final qx = q.x;
    final qy = q.y;
    final qz = q.z;
    final qw = q.w;
    final vx = v.x;
    final vy = v.y;
    final vz = v.z;
    final tx = 2.0 * (qy * vz - qz * vy);
    final ty = 2.0 * (qz * vx - qx * vz);
    final tz = 2.0 * (qx * vy - qy * vx);
    v.setValues(
      vx + qw * tx + (qy * tz - qz * ty),
      vy + qw * ty + (qz * tx - qx * tz),
      vz + qw * tz + (qx * ty - qy * tx),
    );
  }

  static void _slerpInPlace(Quaternion a, Quaternion b, double t) {
    var bx = b.x;
    var by = b.y;
    var bz = b.z;
    var bw = b.w;
    var dot = a.x * bx + a.y * by + a.z * bz + a.w * bw;
    if (dot < 0.0) {
      dot = -dot;
      bx = -bx;
      by = -by;
      bz = -bz;
      bw = -bw;
    }
    if (dot > 0.9995) {
      a
        ..setValues(
          a.x + t * (bx - a.x),
          a.y + t * (by - a.y),
          a.z + t * (bz - a.z),
          a.w + t * (bw - a.w),
        )
        ..normalize();
      return;
    }
    final theta0 = math.acos(dot.clamp(-1.0, 1.0));
    final sinTheta0 = math.sin(theta0);
    final theta = theta0 * t;
    final s0 = math.sin(theta0 - theta) / sinTheta0;
    final s1 = math.sin(theta) / sinTheta0;
    a
      ..setValues(
        s0 * a.x + s1 * bx,
        s0 * a.y + s1 * by,
        s0 * a.z + s1 * bz,
        s0 * a.w + s1 * bw,
      )
      ..normalize();
  }

  static ExerciseClip _syntheticRestClip({
    required ExerciseRig rig,
    required String rigName,
    required List<ClipShadow> shadows,
  }) {
    return ExerciseClip(
      header: ClipHeader(
        rig: rigName,
        rigHash: rig.sha256Hash ?? '',
        fps: 30,
        steps: const [],
        paths: const {},
        counts: rig.header.counts,
        colors: rig.header.colors,
        shadows: shadows,
        layout: const {},
      ),
      payload: Uint8List(0),
    );
  }

  void _initRigRest(String rigName) {
    final names = rig.header.joints;
    final n = names.length;
    final hasSpine = names.contains('spine');

    _joints = [
      for (final name in names) _makeJoint(name, rigName, hasSpine),
    ];

    _now = Float64List(n * 12);
    _real = Float64List(n * 4);
    _dual = Float64List(n * 4);

    spans = rig.spans;
    _bones = rig.bones;
    _bind = rig.bind;
    weld = rig.weld;

    points = Float32List(spans.length * 3);
    normals = Float32List(spans.length * 3);
    _arm = Uint8List(spans.length);
    _rest = Float32List(spans.length * 3);

    final va = Vector3.zero();
    final vb = Vector3.zero();
    var c = 0;
    for (var i = 0; i < spans.length; i++) {
      va.setZero();
      final count = spans[i];
      for (var j = 0; j < count; j++, c++) {
        final joint = _joints[_bones[c]];
        final w = _bind[4 * c + 3];
        vb.setValues(_bind[4 * c], _bind[4 * c + 1], _bind[4 * c + 2]);
        _rotateVector(joint.rest, vb);
        va
          ..add(vb)
          ..addScaled(joint.origin, w);
        if (count > 1 &&
            w > 0 &&
            (joint.name.startsWith('upper') || joint.name.startsWith('fore'))) {
          _arm[i] = 1;
        }
      }
      _rest[3 * i] = va.x;
      _rest[3 * i + 1] = va.y;
      _rest[3 * i + 2] = va.z;
    }
  }

  void _buildTriangles() {
    triangles = Uint16List(indices.length);
    for (var i = 0; i < indices.length; i++) {
      triangles[i] = weld[indices[i]];
    }
  }

  static _Joint _makeJoint(String name, String rigName, bool hasSpine) {
    final female = rigName.endsWith('-female');
    final open = rigName.contains('-palm-');
    final height = female ? 1.71 : 1.82;
    final s = name.endsWith('L') ? -1.0 : 1.0;
    Vector3 at(double x, double y, double z) =>
        Vector3(s * x * height, y * height, z * height);

    Vector3? pivot;
    final rest = Quaternion.identity();
    final origin = Vector3.zero();

    if (name.startsWith('upper')) {
      pivot = female ? at(0.081, 0.795, -0.039) : at(0.106, 0.782, -0.029);
    }
    if (name.startsWith('fore')) {
      pivot = female ? at(0.132, 0.646, -0.035) : at(0.162, 0.641, -0.032);
    }
    if (name.startsWith('grip')) {
      final along = Vector3(
        s * (open ? 0.38 : (female ? 0.43 : 0.35)),
        -1,
        open ? 0.12 : 0.1,
      )..normalize();
      final side = along.cross(Vector3(0, 0, open ? -1 : 1))..normalize();
      final forward = side.cross(along);
      final basis = Matrix3.columns(side, along, forward);
      rest
        ..setFromRotation(basis)
        ..normalize();
      final offset = Vector3(0, 0.09, open ? 0 : 0.015);
      _rotateVector(rest, offset);
      origin
        ..setFrom(female ? at(0.184, 0.541, 0) : at(0.212, 0.52, -0.004))
        ..add(offset);
      pivot = Vector3.zero();
    }
    if (hasSpine && (name == 'spine' || name == 'pelvis')) {
      origin.y = 0.6 * height;
    }
    return _Joint(name: name, pivot: pivot, rest: rest, origin: origin);
  }
}
