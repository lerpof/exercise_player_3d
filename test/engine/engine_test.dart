import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/equipment_solver.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/paint_solver.dart';
import 'package:exercise_player_3d/src/engine/playback_engine.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart';

import '../test_helpers.dart';

void main() {
  group('SkinningEngine', () {
    test('poses vertices via LBS and recomputes unit normals', () {
      final synRig = buildSyntheticRig();
      final clipBytes = buildSyntheticClip(rigHash: synRig.sha256Hex);
      final clip = Ttf1Parser.parseClip(clipBytes);
      final rig = RigParser.parse(
        headerJson: synRig.json,
        binary: synRig.bin,
        expectedSha256: synRig.sha256Hex,
      );

      final engine = SkinningEngine(clip: clip, rig: rig)..pose(0);
      expect(engine.points[0], closeTo(0, 1e-5));
      expect(engine.points[1], closeTo(0, 1e-5));
      expect(engine.points[3], closeTo(1, 1e-5));
      expect(engine.points[7], closeTo(1, 1e-5));
      // Normal of (0,0,0)-(1,0,0)-(0,1,0) is +Z
      expect(engine.normals[2], closeTo(1, 1e-5));

      // Frame 1: shifted by +0.5 on Y
      engine.pose(1);
      expect(engine.points[1], closeTo(0.5, 1e-5));
      expect(engine.points[4], closeTo(0.5, 1e-5));
      expect(engine.points[7], closeTo(1.5, 1e-5));
    });

    test('restPoints exposes exact rest coordinates as unmodifiable view', () {
      final synRig = buildSyntheticRig();
      final clipBytes = buildSyntheticClip(rigHash: synRig.sha256Hex);
      final clip = Ttf1Parser.parseClip(clipBytes);
      final rig = RigParser.parse(
        headerJson: synRig.json,
        binary: synRig.bin,
        expectedSha256: synRig.sha256Hex,
      );

      final engine = SkinningEngine(clip: clip, rig: rig);
      expect(engine.restPoints, isA<Float32List>());
      expect(engine.restPoints.length, 9);
      // v0=(0,0,0), v1=(1,0,0), v2=(0,1,0)
      expect(
        engine.restPoints,
        orderedEquals(<double>[0, 0, 0, 1, 0, 0, 0, 1, 0]),
      );

      // Posing frame 1 modifies points, not restPoints.
      engine.pose(1);
      expect(engine.points[1], closeTo(0.5, 1e-5));
      expect(engine.restPoints[1], closeTo(0, 1e-5));

      expect(() => engine.restPoints[0] = 42, throwsUnsupportedError);
    });

    test('dual-quaternion skinning preserves distance for 2-bone arm vertex', () {
      // Rig with upperL + fore0L, one 2-bone vertex at (1, 0, 0) rotated 90 deg around Z
      final weld = Uint16List.fromList([0, 1, 2]);
      final uv = Uint16List.fromList([0, 0, 1, 0, 0, 1]);
      final indices = Uint16List.fromList([0, 1, 2]);
      final spans = Uint8List.fromList([2, 1, 1]);
      final bones = Uint8List.fromList([0, 1, 0, 0]);
      final bind = Float32List.fromList([
        // v0 weighted 0.5 upperL + 0.5 fore0L at (1, 0, 0)
        0.5, 0, 0, 0.5,
        0.5, 0, 0, 0.5,
        // v1, v2
        0, 0, 0, 1,
        0, 1, 0, 1,
      ]);

      final b = BytesBuilder();
      final layout = <String, List<int>>{};
      void add(String k, TypedData d, {int align = 4}) {
        final rem = b.length % align;
        if (rem != 0) b.add(Uint8List(align - rem));
        final off = b.length;
        final raw = d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes);
        b.add(raw);
        layout[k] = [off, raw.length];
      }

      add('weld', weld, align: 2);
      add('uv', uv, align: 2);
      add('indices', indices, align: 2);
      add('spans', spans, align: 1);
      add('bones', bones, align: 1);
      add('bind', bind);

      final rigBin = b.toBytes();
      final rigJson = jsonEncode({
        'layout': layout,
        'joints': ['upperL', 'fore0L'],
        'counts': [3],
        'colors': [0xFFFFFF],
      });
      final rig = RigParser.parse(headerJson: rigJson, binary: rigBin);

      // Pose 0: identity; Pose 1: both joints rotated 90 deg around Z
      final good = Float32List(2 * 2 * 12);
      for (var j = 0; j < 2; j++) {
        // Pose 0 identity
        good[j * 12 + 0] = 1;
        good[j * 12 + 5] = 1;
        good[j * 12 + 10] = 1;
        // Pose 1: 90 deg around Z -> [0, -1, 0, 0; 1, 0, 0, 0; 0, 0, 1, 0]
        final base = (2 + j) * 12;
        good[base + 1] = -1;
        good[base + 4] = 1;
        good[base + 10] = 1;
      }
      final depth = Float32List.fromList([0.0, 0.5, 1.0]);
      final cb = BytesBuilder();
      final cLayout = <String, List<int>>{};
      void addC(String k, TypedData d) {
        final off = cb.length;
        final raw = d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes);
        cb.add(raw);
        cLayout[k] = [off, raw.length];
      }

      addC('depth', depth);
      addC('good', good);

      final clipBytes = buildSyntheticTtf1(
        header: {
          'rig': 'body-grip-male',
          'rigHash': RigParser.computeSha256(rigBin),
          'fps': 30,
          'steps': [
            [0],
          ],
          'paths': {'good': 'good'},
          'counts': [3],
          'colors': [0xFFFFFF],
          'layout': cLayout,
        },
        payload: cb.toBytes(),
      );
      final clip = Ttf1Parser.parseClip(clipBytes);
      final engine = SkinningEngine(clip: clip, rig: rig)..pose(2);
      expect(engine.points[0], closeTo(0, 1e-4));
      expect(engine.points[1], closeTo(1, 1e-4));
      expect(engine.points[2], closeTo(0, 1e-4));
    });
  });

  group('PaintSolver', () {
    test('paintMuscles and paintSpot produce bounded weights in [0, 1]', () {
      final synRig = buildSyntheticRig();
      final clip = Ttf1Parser.parseClip(
        buildSyntheticClip(rigHash: synRig.sha256Hex),
      );
      final rig = RigParser.parse(headerJson: synRig.json, binary: synRig.bin);
      final engine = SkinningEngine(clip: clip, rig: rig)..pose(0);

      final muscleWeights = PaintSolver.paintMuscles(engine, [1.0]);
      expect(muscleWeights.length, rig.skinVertexCount);
      expect(muscleWeights.every((w) => w >= 0.0 && w <= 1.0), isTrue);
      expect(muscleWeights[0], greaterThan(0.5));

      final spotWeights = PaintSolver.paintSpot(engine, 'elbows', 2);
      expect(spotWeights, isNotNull);
      expect(spotWeights![1], closeTo(1.0, 1e-6)); // seed vertex
      expect(spotWeights[2], closeTo(1.0, 1e-6)); // seed vertex
      expect(spotWeights[0], greaterThan(0.0)); // within 2m of seed
    });
  });

  group('EquipmentSolver', () {
    test('stretches unit transform between two endpoints', () {
      final tr = EquipmentTransform()..stretchBetween([0, 0, 0, 0, 2, 0], 0);
      expect(tr.visible, isTrue);
      expect(tr.position.y, closeTo(1.0, 1e-6));
      expect(tr.scale.y, closeTo(2.0, 1e-6));
    });

    test('builds cylinder, box, and ball primitives', () {
      for (final shape in ClipPartShape.values) {
        final mesh = PrimitiveMeshFactory.build(shape, 0x112233);
        expect(mesh.vertexCount, greaterThan(0));
        expect(mesh.triangleCount, greaterThan(0));
        expect(mesh.header.colors.single, 0x112233);
      }
    });
  });

  group('OrbitCamera & PlaybackEngine', () {
    test('PlaybackEngine advances clock, blends forms, and respects reduced motion', () {
      final synRig = buildSyntheticRig();
      final clip = Ttf1Parser.parseClip(
        buildSyntheticClip(rigHash: synRig.sha256Hex),
      );
      final rig = RigParser.parse(headerJson: synRig.json, binary: synRig.bin);
      final skin = SkinningEngine(clip: clip, rig: rig);

      final playback = PlaybackEngine()..show(skin);
      expect(playback.frame, 0);
      expect(playback.frameCount, 2);

      // Advance 1 frame at 30 fps
      final changed = playback.tick(1.0 / 30.0);
      expect(changed, isTrue);
      expect(playback.frame, 1);

      // Smooth form cross-blend over 0.6s
      const mistake = ExerciseMistake(
        id: 'flare',
        region: 'elbows',
        label: 'Elbows flare out',
      );
      playback
        ..compare(mistake, wrong: true)
        ..tick(0.3);
      expect(playback.weights['flare'], greaterThan(0.0));
      expect(playback.weights['flare'], lessThan(1.0));
      playback.tick(0.4);
      expect(playback.weights['flare'], closeTo(1.0, 1e-6));

      // Reduced motion jumps immediately
      playback
        ..still = true
        ..compare(mistake, wrong: false);
      expect(playback.weights, {'good': 1.0});
    });

    test('OrbitCamera yields auto-orbit on takeControl and computes ray', () {
      final camera = OrbitCamera()
        ..show(
          ClipFraming(
            center: Vector3(0, 1, 0),
            from: Vector3(0, 0, 1),
            height: 2,
            width: 2,
          ),
          null,
        )
        ..place(1);

      final initialEyeX = camera.eye.x;
      camera
        ..tick(1, autoOrbit: true)
        ..place(1);
      expect(camera.eye.x, isNot(closeTo(initialEyeX, 1e-5)));

      camera.takeControl();
      final afterTakeX = camera.eye.x;
      camera
        ..tick(1, autoOrbit: true)
        ..place(1);
      expect(camera.eye.x, closeTo(afterTakeX, 1e-6));

      final centerRay = camera.ray(0, 0, 1);
      expect(centerRay.length, closeTo(1, 1e-5));
      expect(camera.viewProjectionMatrix(1).determinant(), isNot(0));

      // Drag and zoom clamping
      camera
        ..drag(math.pi / 4, 10)
        ..zoom(100)
        ..place(1);
      expect(camera.distance, greaterThan(0.0));
    });
  });
}
