import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/equipment_solver.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/canvas_renderer.dart';
import 'package:exercise_player_3d/src/rendering/equipment_subdivider.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:exercise_player_3d/src/rendering/scene_assembler.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart';

import '../../tool/eval/occlusion_validator.dart';
import '../test_helpers.dart';

ExerciseEquipment _buildEquipment({
  required List<double> positions,
  required List<int> indices,
  List<double>? normals,
  List<int>? counts,
  List<int>? colors,
}) {
  final vertCount = positions.length ~/ 3;
  final nrm = normals ??
      [
        for (var i = 0; i < vertCount; i++) ...[0.0, 1.0, 0.0],
      ];
  return ExerciseEquipment(
    header: EquipmentHeader(
      layout: const {},
      counts: List<int>.unmodifiable(counts ?? [indices.length]),
      colors: List<int>.unmodifiable(colors ?? [0xCCCCCC]),
    ),
    positions: Float32List.fromList(positions),
    normals: Float32List.fromList(nrm),
    indices: Uint16List.fromList(indices),
  );
}

double _maxScaledEdge(
  ExerciseEquipment mesh, {
  Vector3? scale,
}) {
  final sx = scale?.x.abs() ?? 1.0;
  final sy = scale?.y.abs() ?? 1.0;
  final sz = scale?.z.abs() ?? 1.0;
  final pos = mesh.positions;
  final idx = mesh.indices;
  var maxLen = 0.0;
  for (var i = 0; i + 2 < idx.length; i += 3) {
    final verts = [idx[i], idx[i + 1], idx[i + 2]];
    for (var e = 0; e < 3; e++) {
      final a = verts[e] * 3;
      final b = verts[(e + 1) % 3] * 3;
      final dx = (pos[a] - pos[b]) * sx;
      final dy = (pos[a + 1] - pos[b + 1]) * sy;
      final dz = (pos[a + 2] - pos[b + 2]) * sz;
      final len = math.sqrt(dx * dx + dy * dy + dz * dz);
      if (len > maxLen) maxLen = len;
    }
  }
  return maxLen;
}

({ExerciseRig rig, String sha256Hex}) _buildCustomRig({
  required List<double> skinPoints,
  required List<int> indices,
}) {
  final skinCount = skinPoints.length ~/ 3;
  final weld = Uint16List.fromList([for (var i = 0; i < skinCount; i++) i]);
  final uv = Uint16List(skinCount * 2);
  final idx = Uint16List.fromList(indices);
  final spans = Uint8List.fromList(List<int>.filled(skinCount, 1));
  final bones = Uint8List(skinCount);
  final bind = Float32List(skinCount * 4);
  for (var i = 0; i < skinCount; i++) {
    bind[i * 4] = skinPoints[i * 3];
    bind[i * 4 + 1] = skinPoints[i * 3 + 1];
    bind[i * 4 + 2] = skinPoints[i * 3 + 2];
    bind[i * 4 + 3] = 1.0;
  }

  final builder = BytesBuilder();
  final layout = <String, List<int>>{};
  void addSection(String name, TypedData data, {int align = 4}) {
    final rem = builder.length % align;
    if (rem != 0) builder.add(Uint8List(align - rem));
    final offset = builder.length;
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    builder.add(bytes);
    layout[name] = [offset, bytes.length];
  }

  addSection('weld', weld, align: 2);
  addSection('uv', uv, align: 2);
  addSection('indices', idx, align: 2);
  addSection('spans', spans, align: 1);
  addSection('bones', bones, align: 1);
  addSection('bind', bind);

  final bin = builder.toBytes();
  final sha256Hex = RigParser.computeSha256(bin);
  final jsonStr = jsonEncode({
    'layout': layout,
    'joints': ['pelvis'],
    'counts': [indices.length],
    'colors': [0xBDC6C7],
  });
  return (
    rig: RigParser.parse(headerJson: jsonStr, binary: bin),
    sha256Hex: sha256Hex,
  );
}

ExerciseClip _buildClipForRig(
  ExerciseRig rig,
  String rigHash, {
  String? stationary,
}) {
  final depth = Float32List.fromList([0.0, 1.0]);
  final good = Float32List.fromList([
    1, 0, 0, 0, //
    0, 1, 0, 0, //
    0, 0, 1, 0, //
    1, 0, 0, 0, //
    0, 1, 0, 0, //
    0, 0, 1, 0, //
  ]);
  final faces = Uint16List.fromList([0]);
  final builder = BytesBuilder();
  final layout = <String, List<int>>{};
  void addSection(String name, TypedData data, {int align = 4}) {
    final rem = builder.length % align;
    if (rem != 0) builder.add(Uint8List(align - rem));
    final offset = builder.length;
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    builder.add(bytes);
    layout[name] = [offset, bytes.length];
  }

  addSection('depth', depth);
  addSection('good', good);
  addSection('faces', faces, align: 2);

  final bytes = buildSyntheticTtf1(
    header: <String, Object?>{
      'rig': 'test-rig',
      'rigHash': rigHash,
      'fps': 30,
      'steps': [
        [0],
      ],
      'paths': {'good': 'good'},
      'counts': [rig.drawnVertexCount],
      'colors': [0xBDC6C7],
      'camera': {
        'center': [0.0, 0.0, 0.0],
        'from': [0.0, 0.0, 1.0],
        'height': 2.2,
        'width': 2.2,
      },
      'bounds': [
        [-1.5, -1.5, -1.5],
        [1.5, 1.5, 1.5],
      ],
      if (stationary != null) 'stationary': stationary,
      'layout': layout,
    },
    payload: builder.toBytes(),
  );
  return Ttf1Parser.parseClip(bytes);
}

void main() {
  group('EquipmentSubdivider', () {
    test(
      'subdivides 2.0 m x 0.04 m bar via longest-edge bisection without short-axis blow-up',
      () {
        final bar = _buildEquipment(
          positions: [
            -1.0, 0.0, -0.02, // 0
            1.0, 0.0, -0.02, // 1
            1.0, 0.0, 0.02, // 2
            -1.0, 0.0, 0.02, // 3
          ],
          indices: [0, 1, 2, 0, 2, 3],
        );

        final subdivider = EquipmentSubdivider();
        final out = subdivider.subdivide(bar);

        expect(out, isNot(same(bar)));
        expect(
          _maxScaledEdge(out),
          lessThanOrEqualTo(EquipmentSubdivider.defaultMaxEdgeLength + 1e-6),
        );
        // Longest-edge bisection avoids 4^5 uniform explosion (2048 tris) and
        // never splits the 0.04 m short boundary edges.
        expect(out.triangleCount, lessThan(600));
        expect(out.vertexCount, lessThan(300));
        expect(out.header.counts.single, out.indices.length);

        for (var v = 0; v < out.vertexCount; v++) {
          final x = out.positions[v * 3];
          final z = out.positions[v * 3 + 2];
          expect(x, inInclusiveRange(-1.0001, 1.0001));
          expect(out.positions[v * 3 + 1], closeTo(0.0, 1e-6));
          expect(z, inInclusiveRange(-0.0201, 0.0201));
          if ((x - (-1.0)).abs() < 1e-5 || (x - 1.0).abs() < 1e-5) {
            expect(z.abs(), closeTo(0.02, 1e-5));
          }
          expect(out.normals[v * 3], closeTo(0.0, 1e-5));
          expect(out.normals[v * 3 + 1], closeTo(1.0, 1e-5));
          expect(out.normals[v * 3 + 2], closeTo(0.0, 1e-5));
        }
      },
    );

    test('subdivides unit mesh using non-uniform world scale', () {
      final cylinder = PrimitiveMeshFactory.cylinder(color: 0x334455);
      final scale = Vector3(0.04, 2, 0.04);
      final subdivider = EquipmentSubdivider();
      final out = subdivider.subdivide(cylinder, scale: scale);

      expect(
        _maxScaledEdge(out, scale: scale),
        lessThanOrEqualTo(EquipmentSubdivider.defaultMaxEdgeLength + 1e-6),
      );
      expect(out.header.colors, equals([0x334455]));
      expect(out.header.counts.single, out.indices.length);
    });

    test(
      'preserves multi-material groups without sharing midpoint vertices across groups and normalizes normals',
      () {
        // Group 0 and Group 1 share edge (0, 1).
        // Vertices 0 and 1 have opposite normals (0,1,0) and (0,-1,0) to verify
        // zero-sum normal fallback; vertex 3 has (1,0,0) for smooth normalization.
        final mesh = _buildEquipment(
          positions: [
            -0.4, 0.0, 0.0, // 0
            0.4, 0.0, 0.0, // 1
            0.0, 0.4, 0.0, // 2
            0.0, -0.4, 0.0, // 3
          ],
          normals: [
            0.0, 1.0, 0.0, // 0
            0.0, -1.0, 0.0, // 1 (opposite to 0)
            0.0, 0.0, 1.0, // 2
            1.0, 0.0, 0.0, // 3
          ],
          indices: [
            0, 1, 2, // group 0
            1, 0, 3, // group 1
          ],
          counts: [3, 3],
          colors: [0xFF0000, 0x00FF00],
        );

        final out = EquipmentSubdivider().subdivide(mesh);
        expect(out.header.colors, equals([0xFF0000, 0x00FF00]));
        expect(out.header.counts, hasLength(2));
        expect(
          out.header.counts[0] + out.header.counts[1],
          equals(out.indices.length),
        );
        expect(_maxScaledEdge(out), lessThanOrEqualTo(0.08 + 1e-6));

        final g0NewVerts = <int>{};
        final g1NewVerts = <int>{};
        final c0 = out.header.counts[0];
        for (var i = 0; i < c0; i++) {
          final vi = out.indices[i];
          expect(vi, lessThan(out.vertexCount));
          if (vi >= 4) g0NewVerts.add(vi);
        }
        for (var i = c0; i < out.indices.length; i++) {
          final vi = out.indices[i];
          expect(vi, lessThan(out.vertexCount));
          if (vi >= 4) g1NewVerts.add(vi);
        }
        expect(g0NewVerts, isNotEmpty);
        expect(g1NewVerts, isNotEmpty);
        expect(g0NewVerts.intersection(g1NewVerts), isEmpty);

        // Every vertex normal must be finite and unit-length.
        for (var v = 0; v < out.vertexCount; v++) {
          final nx = out.normals[v * 3];
          final ny = out.normals[v * 3 + 1];
          final nz = out.normals[v * 3 + 2];
          expect(nx.isFinite && ny.isFinite && nz.isFinite, isTrue);
          final len = math.sqrt(nx * nx + ny * ny + nz * nz);
          expect(len, closeTo(1.0, 1e-5));
        }
      },
    );

    test('returns original mesh instance unchanged when all edges fit', () {
      final small = _buildEquipment(
        positions: [
          0.0, 0.0, 0.0, //
          0.05, 0.0, 0.0, //
          0.0, 0.05, 0.0, //
        ],
        indices: [0, 1, 2],
      );

      final out = EquipmentSubdivider().subdivide(small);
      expect(out, same(small));
    });

    test('deduplicates subdivided meshes for identical source and scale', () {
      final bar = _buildEquipment(
        positions: [
          -0.5, 0.0, 0.0, //
          0.5, 0.0, 0.0, //
          0.0, 0.2, 0.0, //
        ],
        indices: [0, 1, 2],
      );
      final subdivider = EquipmentSubdivider();
      final res = subdivider.subdivideScene([
        (mesh: bar, scale: Vector3(1, 1, 1)),
        (mesh: bar, scale: Vector3(1, 1, 1)),
        (mesh: bar, scale: Vector3(1, 2, 1)),
      ]);

      expect(res, hasLength(3));
      expect(res[0], same(res[1]));
      expect(res[0], isNot(same(res[2])));
    });

    test(
      'adaptive vertex-budget backs off maxEdgeLength cleanly without truncating instances',
      () {
        // Large 3 m x 3 m quad per instance; 30 distinct mesh instances would
        // exceed 60,000 vertices at 0.08 m (~3,000+ verts each) and must back off.
        final instances = [
          for (var i = 0; i < 30; i++)
            (
              mesh: _buildEquipment(
                positions: [
                  -1.5, 0.0, -1.5, //
                  1.5, 0.0, -1.5, //
                  1.5, 0.0, 1.5, //
                  -1.5, 0.0, 1.5, //
                ],
                indices: [0, 1, 2, 0, 2, 3],
              ),
              scale: Vector3(1, 1, 1),
            ),
        ];

        final subdivider = EquipmentSubdivider();
        final out = subdivider.subdivideScene(instances);

        expect(out, hasLength(30));
        final totalVerts = out.fold<int>(0, (sum, m) => sum + m.vertexCount);
        expect(
          totalVerts,
          lessThanOrEqualTo(EquipmentSubdivider.defaultMaxTotalVertices),
        );
        for (var i = 0; i < out.length; i++) {
          expect(
            out[i].triangleCount,
            greaterThan(instances[i].mesh.triangleCount),
          );
        }

        // Also test tight custom budget backoff.
        final tightSubdivider = EquipmentSubdivider(maxTotalVertices: 400);
        final tightOut =
            tightSubdivider.subdivideScene(instances.take(4).toList());
        expect(tightOut, hasLength(4));
        final tightVerts =
            tightOut.fold<int>(0, (sum, m) => sum + m.vertexCount);
        expect(tightVerts, lessThanOrEqualTo(400));
        for (var i = 0; i < tightOut.length; i++) {
          expect(
            tightOut[i].triangleCount,
            greaterThan(instances[i].mesh.triangleCount),
          );
        }
      },
    );

    test(
      'OcclusionValidator integration: long bench-like quad crossing near body passes with 0 errors after SceneAssembler subdivision',
      () {
        // Body triangle sits at z = 0.0.
        // Long bench-like quad spans y in [-0.9, 0.9] and tilts slightly from
        // z = +0.25 (bottom) to z = -0.25 (top) -> avgZ = 0.0, causing severe
        // bodyEquipmentOcclusion without subdivision when avgZ puts part of the
        // bench in front of/behind the body across the same depth span.
        final builtRig = _buildCustomRig(
          skinPoints: [
            -0.6, -0.8, 0.0, //
            0.6, -0.8, 0.0, //
            0.0, 0.8, 0.0, //
          ],
          indices: [0, 1, 2],
        );
        final longBench = _buildEquipment(
          positions: [
            -0.4, -0.9, 0.25, // 0
            0.4, -0.9, 0.25, // 1
            0.4, 0.9, -0.25, // 2
            -0.4, 0.9, -0.25, // 3
          ],
          normals: [
            0, 0, 1, //
            0, 0, 1, //
            0, 0, 1, //
            0, 0, 1, //
          ],
          indices: [0, 1, 2, 0, 2, 3],
        );
        final clip = _buildClipForRig(
          builtRig.rig,
          builtRig.sha256Hex,
          stationary: 'bench',
        );
        final assets = ExerciseSceneAssets(
          clip: clip,
          rig: builtRig.rig,
          equipment: {'bench': longBench},
          skinBytes: Uint8List(0),
        );
        final skin = SkinningEngine(clip: clip, rig: builtRig.rig)..pose(0);
        final camera = OrbitCamera()
          ..show(clip.header.camera!, clip.header.bounds);

        // Baseline without subdivision fails OcclusionValidator.
        final rawScene = RenderSceneData(
          skin: skin,
          camera: camera,
          equipment: [
            RenderEquipmentInstance(
              mesh: longBench,
              transform: EquipmentTransform(),
            ),
          ],
          paintWeights: Float32List(builtRig.rig.skinVertexCount),
          theme: ExerciseTheme.softBlue,
          accent: const Color(0xFFFF5A4E),
          isMistakeHighlight: false,
        );
        final validator = OcclusionValidator();
        final rawOrder = CanvasExerciseRenderer()
            .inspectDrawOrder(const Size(160, 160), rawScene);
        final rawEval = validator.evaluateDrawOrder(rawOrder);
        expect(rawEval.bodyEquipmentWrongPixels, greaterThan(100));

        // Assembled via SceneAssembler (with EquipmentSubdivider) passes with 0 anomalies.
        final assembler = SceneAssembler(assets: assets, skin: skin);
        final anomalies = validator.validateMode(
          skin: skin,
          assembler: assembler,
          mode: 'good',
        );
        expect(anomalies, isEmpty);
      },
    );

    test(
      'refines oversized triangles within remaining vertex budget after coarse uniform backoff',
      () {
        // 10 disconnected 2.0 m x 0.04 m quads in heavyMesh + 1 quad in lightMesh.
        // Uniform 0.36 m exceeds maxTotalVertices=425, forcing uniform backoff to
        // 0.54 m (~200 verts), leaving >200 unused vertices. Refinement should
        // bring heavyMesh below 0.36 m within 425.
        final heavyPos = <double>[];
        final heavyIdx = <int>[];
        for (var q = 0; q < 10; q++) {
          final base = q * 4;
          final y = q * 0.1;
          heavyPos.addAll([
            0.0, y, 0.0, //
            2.0, y, 0.0, //
            2.0, y + 0.04, 0.0, //
            0.0, y + 0.04, 0.0, //
          ]);
          heavyIdx.addAll([base, base + 1, base + 2, base, base + 2, base + 3]);
        }
        final heavyMesh = _buildEquipment(
          positions: heavyPos,
          indices: heavyIdx,
        );
        final lightMesh = _buildEquipment(
          positions: [
            0.0, 0.0, 0.0, //
            1.8, 0.0, 0.0, //
            1.8, 0.04, 0.0, //
            0.0, 0.04, 0.0, //
          ],
          indices: [0, 1, 2, 0, 2, 3],
        );

        final subdivider = EquipmentSubdivider(maxTotalVertices: 425);
        final out = subdivider.subdivideScene([
          (mesh: heavyMesh, scale: Vector3(1, 1, 1)),
          (mesh: lightMesh, scale: Vector3(1, 1, 1)),
        ]);

        expect(out, hasLength(2));
        final totalVerts = out[0].vertexCount + out[1].vertexCount;
        expect(totalVerts, lessThanOrEqualTo(425));
        expect(_maxScaledEdge(out[0]), lessThan(0.36));
        expect(_maxScaledEdge(out[1]), lessThanOrEqualTo(0.54));
      },
    );
  });
}
