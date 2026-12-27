import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/models/body_anatomy.dart';
import 'package:exercise_player_3d/src/rendering/hit_tester.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart';

/// Builds a 3-triangle rig in the XY plane facing +Z for ray-triangle tests:
/// - Tri 0 centered near (-1, 0, 0)
/// - Tri 1 centered near (0, 0, 0)
/// - Tri 2 centered near (1, 0, 0)
ExerciseRig _buildHitTestRig() {
  const vertices = <List<double>>[
    [-1.3, -0.3, 0.0], // 0
    [-0.7, -0.3, 0.0], // 1
    [-1.0, 0.3, 0.0], // 2
    [-0.3, -0.3, 0.0], // 3
    [0.3, -0.3, 0.0], // 4
    [0.0, 0.3, 0.0], // 5
    [0.7, -0.3, 0.0], // 6
    [1.3, -0.3, 0.0], // 7
    [1.0, 0.3, 0.0], // 8
  ];
  const triIndices = <int>[
    0, 1, 2, // tri 0
    3, 4, 5, // tri 1
    6, 7, 8, // tri 2
  ];

  final vertCount = vertices.length;
  final weld = Uint16List.fromList(List<int>.generate(vertCount, (i) => i));
  final uv = Uint16List(vertCount * 2);
  final indices = Uint16List.fromList(triIndices);
  final spans = Uint8List.fromList(List<int>.filled(vertCount, 1));
  final bones = Uint8List(vertCount);
  final bind = Float32List(vertCount * 4);
  for (var i = 0; i < vertCount; i++) {
    bind[i * 4] = vertices[i][0];
    bind[i * 4 + 1] = vertices[i][1];
    bind[i * 4 + 2] = vertices[i][2];
    bind[i * 4 + 3] = 1.0;
  }

  final builder = BytesBuilder();
  final layout = <String, List<int>>{};
  void add(String name, TypedData data, {int align = 4}) {
    final rem = builder.length % align;
    if (rem != 0) builder.add(Uint8List(align - rem));
    final off = builder.length;
    final raw = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    builder.add(raw);
    layout[name] = [off, raw.length];
  }

  add('weld', weld, align: 2);
  add('uv', uv, align: 2);
  add('indices', indices, align: 2);
  add('spans', spans, align: 1);
  add('bones', bones, align: 1);
  add('bind', bind);

  final bin = builder.toBytes();
  final jsonStr = jsonEncode({
    'layout': layout,
    'joints': ['pelvis'],
    'counts': [triIndices.length],
    'colors': [0xBDC6C7],
  });
  return RigParser.parse(headerJson: jsonStr, binary: bin);
}

void main() {
  group('ExerciseHitTester.pickAnatomyMuscle', () {
    const viewport = Size(400, 400);
    late SkinningEngine skin;
    late OrbitCamera camera;
    late BodyAnatomy anatomy;
    late Offset tri0Pos;
    late Offset tri1Pos;
    late Offset tri2Pos;

    setUp(() {
      final rig = _buildHitTestRig();
      skin = SkinningEngine.restPose(
        rig: rig,
        rigName: 'body-palm-flat-male',
      );
      camera = OrbitCamera()
        ..show(
          ClipFraming(
            center: Vector3(0, 0, 0),
            from: Vector3(0, 0, 1),
            height: 4,
            width: 4,
          ),
          null,
        );
      final vp = camera.viewProjectionMatrix(viewport.height / viewport.width);
      tri0Pos = ExerciseHitTester.projectPoint(
        Vector3(-1, 0, 0),
        vp,
        viewport,
      )!;
      tri1Pos = ExerciseHitTester.projectPoint(
        Vector3(0, 0, 0),
        vp,
        viewport,
      )!;
      tri2Pos = ExerciseHitTester.projectPoint(
        Vector3(1, 0, 0),
        vp,
        viewport,
      )!;

      // Tri 0 -> single muscle ('Chest')
      // Tri 1 -> overlapping muscles ('Biceps', 'Shoulders', 'Triceps')
      // Tri 2 -> unmapped body skin
      anatomy = BodyAnatomy(
        rig: 'body-palm-flat-male',
        muscles: const ['Biceps', 'Chest', 'Shoulders', 'Triceps'],
        counts: const [1, 1, 1, 1],
        faces: Uint16List.fromList([1, 0, 1, 1]),
      );
    });

    test('returns canonical muscle name when hitting mapped triangle', () {
      expect(
        ExerciseHitTester.pickAnatomyMuscle(
          localPosition: tri0Pos,
          viewportSize: viewport,
          camera: camera,
          skin: skin,
          anatomy: anatomy,
        ),
        'Chest',
      );
    });

    test('returns null for unmapped body triangle, background, and empty size',
        () {
      // Unmapped skin triangle (tri 2).
      expect(
        ExerciseHitTester.pickAnatomyMuscle(
          localPosition: tri2Pos,
          viewportSize: viewport,
          camera: camera,
          skin: skin,
          anatomy: anatomy,
        ),
        isNull,
      );

      // Background miss.
      expect(
        ExerciseHitTester.pickAnatomyMuscle(
          localPosition: const Offset(5, 5),
          viewportSize: viewport,
          camera: camera,
          skin: skin,
          anatomy: anatomy,
        ),
        isNull,
      );

      // Empty viewport.
      expect(
        ExerciseHitTester.pickAnatomyMuscle(
          localPosition: tri0Pos,
          viewportSize: Size.zero,
          camera: camera,
          skin: skin,
          anatomy: anatomy,
        ),
        isNull,
      );
    });

    test(
        'resolves overlapping boundary triangles by activation, selection, order',
        () {
      // Highest finite clamped activation wins (beats selectedMuscle).
      expect(
        ExerciseHitTester.pickAnatomyMuscle(
          localPosition: tri1Pos,
          viewportSize: viewport,
          camera: camera,
          skin: skin,
          anatomy: anatomy,
          activations: const {
            'Biceps': 0.3,
            'Shoulders': 0.9,
            'Triceps': double.nan,
          },
          selectedMuscle: 'Biceps',
        ),
        'Shoulders',
      );

      // Clamped >1.0 ties at 1.0, breaking to selectedMuscle when present.
      expect(
        ExerciseHitTester.pickAnatomyMuscle(
          localPosition: tri1Pos,
          viewportSize: viewport,
          camera: camera,
          skin: skin,
          anatomy: anatomy,
          activations: const {'Biceps': 1.5, 'Triceps': 2.0},
          selectedMuscle: 'Triceps',
        ),
        'Triceps',
      );

      // All zero / non-finite activations tie-break to selectedMuscle if candidate.
      expect(
        ExerciseHitTester.pickAnatomyMuscle(
          localPosition: tri1Pos,
          viewportSize: viewport,
          camera: camera,
          skin: skin,
          anatomy: anatomy,
          activations: const {'Shoulders': double.infinity, 'Triceps': -1.0},
          selectedMuscle: 'Shoulders',
        ),
        'Shoulders',
      );

      // Tie without candidate selectedMuscle breaks to lowest canonical index.
      expect(
        ExerciseHitTester.pickAnatomyMuscle(
          localPosition: tri1Pos,
          viewportSize: viewport,
          camera: camera,
          skin: skin,
          anatomy: anatomy,
          activations: const {'Shoulders': 0.5, 'Triceps': 0.5},
          selectedMuscle: 'Chest', // not on tri 1
        ),
        'Shoulders',
      );

      // Unworked overlapping triangle without selection picks lowest index ('Biceps').
      expect(
        ExerciseHitTester.pickAnatomyMuscle(
          localPosition: tri1Pos,
          viewportSize: viewport,
          camera: camera,
          skin: skin,
          anatomy: anatomy,
        ),
        'Biceps',
      );
    });
  });
}
