import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/paint_solver.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/canvas_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart';

import '../test_helpers.dart';

/// Builds a multi-triangle synthetic rig for restPose and paintAnatomy tests.
///
/// Layout (all vertices in XY plane, facing +Z):
/// - Tri 0 (v0, v1, v2): isolated triangle at x in [0, 1], y in [0, 1]
/// - Tri 1 (v3, v4, v5): connected to Tri 2 along shared edge (v4, v5)
/// - Tri 2 (v4, v6, v5): connected to Tri 1 (adjacent neighbor)
/// - Tri 3 (v7, v8, v9): distant isolated triangle at x in [5, 6]
ExerciseRig _buildMultiTriangleRig() {
  const vertices = <List<double>>[
    [0.0, 0.0, 0.0], // v0
    [1.0, 0.0, 0.0], // v1
    [0.0, 1.0, 0.0], // v2
    [2.0, 0.0, 0.0], // v3
    [3.0, 0.0, 0.0], // v4
    [2.5, 1.0, 0.0], // v5
    [3.5, 1.0, 0.0], // v6
    [5.0, 0.0, 0.0], // v7
    [6.0, 0.0, 0.0], // v8
    [5.0, 1.0, 0.0], // v9
  ];
  const triIndices = <int>[
    0, 1, 2, // tri 0
    3, 4, 5, // tri 1
    4, 6, 5, // tri 2 (CCW -> +Z normal)
    7, 8, 9, // tri 3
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
  final hash = RigParser.computeSha256(bin);
  final jsonStr = jsonEncode({
    'layout': layout,
    'joints': ['pelvis'],
    'counts': [triIndices.length],
    'colors': [0xBDC6C7],
  });

  return RigParser.parse(
    headerJson: jsonStr,
    binary: bin,
    expectedSha256: hash,
  );
}

double _smoothstep(double t) => t * t * (3.0 - 2.0 * t);

void main() {
  group('SkinningEngine.restPose', () {
    test('computes finite vertices, unit normals, and bounds without a clip',
        () {
      final synRig = buildSyntheticRig();
      final rig = RigParser.parse(
        headerJson: synRig.json,
        binary: synRig.bin,
        expectedSha256: synRig.sha256Hex,
      );

      final engine = SkinningEngine.restPose(
        rig: rig,
        rigName: 'body-palm-flat-male',
      );

      expect(engine.frames, 0);
      expect(engine.modes, isEmpty);
      expect(engine.rushes, isFalse);
      expect(engine.clip.header.rig, 'body-palm-flat-male');
      expect(engine.clip.header.rigHash, synRig.sha256Hex);
      expect(engine.clip.header.counts, rig.header.counts);
      expect(engine.clip.header.colors, rig.header.colors);
      expect(engine.clip.header.shadows.length, 1);
      expect(engine.points, orderedEquals(engine.restPoints));
      expect(engine.indices, orderedEquals(rig.indices));

      for (var i = 0; i < engine.points.length; i++) {
        expect(engine.points[i].isFinite, isTrue);
      }

      // Check unit +Z normals for (0,0,0)-(1,0,0)-(0,1,0).
      for (var v = 0; v < rig.skinVertexCount; v++) {
        final nx = engine.normals[v * 3];
        final ny = engine.normals[v * 3 + 1];
        final nz = engine.normals[v * 3 + 2];
        final len = math.sqrt(nx * nx + ny * ny + nz * nz);
        expect(len, closeTo(1.0, 1e-5));
        expect(nz, closeTo(1.0, 1e-5));
      }

      // Calling pose() on a restPose engine is a safe no-op.
      engine.pose(0);
      expect(engine.points, orderedEquals(engine.restPoints));
    });

    test('renders directly through CanvasExerciseRenderer without changes', () {
      final rig = _buildMultiTriangleRig();
      final skin = SkinningEngine.restPose(
        rig: rig,
        rigName: 'body-palm-flat-male',
      );
      final camera = OrbitCamera()
        ..show(
          ClipFraming(
            center: Vector3(2.5, 0.5, 0),
            from: Vector3(0, 0, 1),
            height: 4,
            width: 8,
          ),
          null,
        );

      final renderer = CanvasExerciseRenderer();
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 200, 150));
      renderer.render(
        canvas,
        const Size(200, 150),
        RenderSceneData(
          skin: skin,
          camera: camera,
          equipment: const [],
          paintWeights: Float32List(rig.skinVertexCount),
          theme: ExerciseTheme.studioLight,
          accent: const Color(0xFFFF5A4E),
          isMistakeHighlight: false,
        ),
      );
      final picture = recorder.endRecording();
      expect(picture.approximateBytesUsed, greaterThan(0));
      picture.dispose();
      renderer.dispose();
    });
  });

  group('PaintSolver.paintAnatomy', () {
    late ExerciseRig rig;
    late SkinningEngine skin;
    late BodyAnatomy anatomy;

    setUp(() {
      rig = _buildMultiTriangleRig();
      skin = SkinningEngine.restPose(
        rig: rig,
        rigName: 'body-palm-flat-male',
      );
      anatomy = BodyAnatomy(
        rig: 'body-palm-flat-male',
        muscles: const ['Chest', 'Shoulders', 'Biceps', 'Calves'],
        counts: const [1, 1, 1, 1],
        // Chest -> tri 0 (isolated)
        // Shoulders -> tri 1 (shares edge v4-v5 with tri 2)
        // Biceps -> tri 1 (overlaps Shoulders on tri 1)
        // Calves -> tri 3 (distant isolated)
        faces: Uint16List.fromList([0, 1, 1, 3]),
      );
    });

    test('empty activations without selection returns zero-filled buffer', () {
      final weights = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: anatomy,
        activations: const {},
      );
      expect(weights.length, rig.skinVertexCount);
      expect(weights.every((w) => w == 0.0), isTrue);
    });

    test('partial map highlights worked muscle and smoothed neighbors only',
        () {
      final weights = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: anatomy,
        activations: const {'Shoulders': 1.0},
      );
      // Shoulders vertices (v3, v4, v5) are strongly highlighted.
      expect(weights[3], greaterThan(0.5));
      expect(weights[4], greaterThan(0.2));
      expect(weights[5], greaterThan(0.2));
      // Neighbor vertex v6 shares tri 2 with v4, v5 -> smoothed > 0.
      expect(weights[6], greaterThan(0.0));
      expect(weights[6], lessThan(weights[3]));
      // Disconnected unworked muscles (tri 0, tri 3) stay strictly zero.
      expect(weights[0], 0.0);
      expect(weights[1], 0.0);
      expect(weights[2], 0.0);
      expect(weights[7], 0.0);
      expect(weights[8], 0.0);
      expect(weights[9], 0.0);
    });

    test(
        'scales monotonically across [0.0, 0.3, 0.7, 1.0] via inverse-smoothstep',
        () {
      final levels = <double>[];
      for (final activation in const [0.0, 0.3, 0.7, 1.0]) {
        final weights = PaintSolver.paintAnatomy(
          skin: skin,
          anatomy: anatomy,
          activations: {'Chest': activation},
        );
        // Tri 0 is isolated & uniform, so smoothing keeps its exact level.
        expect(_smoothstep(weights[0]), closeTo(activation, 1e-5));
        levels.add(weights[0]);
      }
      expect(levels[0], 0.0);
      expect(levels[1], greaterThan(levels[0]));
      expect(levels[2], greaterThan(levels[1]));
      expect(levels[3], closeTo(1.0, 1e-5));
    });

    test('clamps negative, > 1, NaN, and infinity safely', () {
      final wNeg = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: anatomy,
        activations: const {'Chest': -0.5},
      );
      expect(wNeg[0], 0.0);

      final wNan = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: anatomy,
        activations: const {'Chest': double.nan},
      );
      expect(wNan[0], 0.0);

      final wInf = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: anatomy,
        activations: const {
          'Chest': double.infinity,
          'Calves': double.negativeInfinity,
        },
      );
      expect(wInf[0], 0.0);
      expect(wInf[7], 0.0);

      final wHigh = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: anatomy,
        activations: const {'Chest': 2.5},
      );
      expect(wHigh[0], closeTo(1.0, 1e-5));
    });

    test('ignores unknown muscle names in activations and selectedMuscle', () {
      final wUnknownOnly = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: anatomy,
        activations: const {'NotAMuscle': 0.9},
        selectedMuscle: 'AlsoUnknown',
      );
      expect(wUnknownOnly.every((w) => w == 0.0), isTrue);

      final baseline = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: anatomy,
        activations: const {'Chest': 0.8},
      );
      final withUnknownSelection = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: anatomy,
        activations: const {'Chest': 0.8},
        selectedMuscle: 'UnknownMuscle',
      );
      expect(withUnknownSelection, orderedEquals(baseline));
    });

    test(
        'selectedMuscle emphasizes selected (even 0.0) and dims unselected worked',
        () {
      final baseline = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: anatomy,
        activations: const {'Chest': 0.8},
      );

      final withSelection = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: anatomy,
        activations: const {'Chest': 0.8, 'Calves': 0.0},
        selectedMuscle: 'Calves',
      );

      // Selected unworked muscle highlights at full emphasis (1.0).
      expect(_smoothstep(withSelection[7]), closeTo(1.0, 1e-5));
      // Unselected worked muscle dims to 25% of its activation (0.8 * 0.25 = 0.2).
      expect(_smoothstep(withSelection[0]), closeTo(0.2, 1e-5));
      expect(withSelection[0], lessThan(baseline[0]));
    });

    test('overlapping triangles take max effective intensity and bounds-check',
        () {
      final boundedAnatomy = BodyAnatomy(
        rig: 'body-palm-flat-male',
        muscles: const ['Shoulders', 'Biceps'],
        counts: const [1, 2],
        // Out-of-range tri 99 must be safely ignored.
        faces: Uint16List.fromList([1, 1, 99]),
      );

      final weights = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: boundedAnatomy,
        activations: const {'Shoulders': 0.2, 'Biceps': 0.9},
      );
      final shouldersOnly = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: boundedAnatomy,
        activations: const {'Shoulders': 0.2},
      );
      final bicepsOnly = PaintSolver.paintAnatomy(
        skin: skin,
        anatomy: boundedAnatomy,
        activations: const {'Biceps': 0.9},
      );

      expect(weights[3], closeTo(bicepsOnly[3], 1e-6));
      expect(weights[3], greaterThan(shouldersOnly[3]));
    });
  });

  group('OrbitCamera.animateTo', () {
    final frontFraming = ClipFraming(
      center: Vector3(0, 0.9, 0),
      from: Vector3(0, 0, 1),
      height: 2,
      width: 1.5,
    );
    final backFraming = ClipFraming(
      center: Vector3(0, 0.9, 0),
      from: Vector3(0, 0, -1),
      height: 2,
      width: 1.5,
    );
    final guideFraming = ClipFraming(
      center: Vector3(0, 1.3, 0),
      from: Vector3(1, 0, 0),
      height: 1,
      width: 1,
    );

    test('snaps immediately with jump: true and preserves _first for reset()',
        () {
      final camera = OrbitCamera()
        ..show(frontFraming, null)
        ..place(1);
      final initialDir = camera.direction.clone();

      camera
        ..animateTo(backFraming, jump: true)
        ..place(1);
      expect(camera.isMoving, isFalse);
      expect(camera.direction.z, closeTo(-1.0, 1e-5));

      camera
        ..reset(jump: true)
        ..place(1);
      expect(camera.isMoving, isFalse);
      expect(camera.direction.x, closeTo(initialDir.x, 1e-5));
      expect(camera.direction.z, closeTo(initialDir.z, 1e-5));
    });

    test('smoothly transitions with jump: false and clears mistake close mode',
        () {
      final camera = OrbitCamera()
        ..show(frontFraming, null)
        // Enter mistake close mode first.
        ..look(guideFraming, mistake: true, jump: true)
        ..animateTo(backFraming)
        ..place(1);

      expect(camera.isMoving, isTrue);

      // Mid-transition: still moving, between guide and back.
      camera
        ..tick(0.22, autoOrbit: false)
        ..place(1);
      expect(camera.isMoving, isTrue);
      expect(camera.direction.z, lessThan(0.0));
      expect(camera.direction.z, greaterThan(-1.0));

      // Finish transition (0.44s total).
      camera
        ..tick(0.3, autoOrbit: false)
        ..place(1);
      expect(camera.isMoving, isFalse);
      expect(camera.direction.z, closeTo(-1.0, 1e-5));
      expect(camera.target.y, closeTo(0.9, 1e-5));

      // Reset still returns to initial frontFraming.
      camera
        ..reset()
        ..tick(0.5, autoOrbit: false)
        ..place(1);
      expect(camera.isMoving, isFalse);
      expect(camera.direction.z, closeTo(1.0, 1e-5));
    });
  });
}
