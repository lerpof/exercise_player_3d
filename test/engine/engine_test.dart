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

    test('dual-quaternion skinning preserves distance for 2-bone arm vertex',
        () {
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

    test('pivot SLERP midpoint rotates forward around joint pivot', () {
      // upperL pivot for body-grip-female: (-0.081, 0.795, -0.039) * 1.71
      const height = 1.71;
      const px = -0.081 * height;
      const py = 0.795 * height;
      const pz = -0.039 * height;

      final weld = Uint16List.fromList([0, 1, 2]);
      final uv = Uint16List.fromList([0, 0, 1, 0, 0, 1]);
      final indices = Uint16List.fromList([0, 1, 2]);
      final spans = Uint8List.fromList([1, 1, 1]);
      final bones = Uint8List.fromList([0, 0, 0]);
      final bind = Float32List.fromList([
        // v0 at pivot, v1 offset +0.2 on X from pivot, v2 offset +0.2 on Y
        px, py, pz, 1,
        px + 0.2, py, pz, 1,
        px, py + 0.2, pz, 1,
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
        'joints': ['upperL'],
        'counts': [3],
        'colors': [0xFFFFFF],
      });
      final rig = RigParser.parse(headerJson: rigJson, binary: rigBin);

      // Key 0: identity. Key 1: +90 deg about Z fixing pivot p: t = p - Rz(90)*p = (px + py, py - px, 0)
      final good = Float32List.fromList([
        1,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        -1,
        0,
        px + py,
        1,
        0,
        0,
        py - px,
        0,
        0,
        1,
        0,
      ]);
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

      final clip = Ttf1Parser.parseClip(
        buildSyntheticTtf1(
          header: {
            'rig': 'body-grip-female',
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
        ),
      );

      final engine = SkinningEngine(clip: clip, rig: rig)..pose(1);
      // Midpoint t=0.5 (+45 deg around Z): pivot stays fixed, v1 rotates +45 deg
      expect(engine.points[0], closeTo(px, 1e-4));
      expect(engine.points[1], closeTo(py, 1e-4));
      expect(engine.points[2], closeTo(pz, 1e-4));
      const d45 = 0.2 * math.sqrt1_2;
      expect(engine.points[3], closeTo(px + d45, 1e-4));
      expect(engine.points[4], closeTo(py + d45, 1e-4));
      expect(engine.points[5], closeTo(pz, 1e-4));
    });

    test('DQS on grip joint with non-identity rest preserves rigid transform',
        () {
      // Build a 2-joint rig (upperL + gripL) matching body-grip-female.
      // Compute gripL rest basis matching Skin.kt to place both joints in a
      // consistent rigid pose (key 0 = rest, key 1 = whole body rotated +90 deg Z).
      const height = 1.71;
      final along = Vector3(-0.43, -1, 0.1)..normalize();
      final side = along.cross(Vector3(0, 0, 1))..normalize();
      final forward = side.cross(along);
      final restMat = Matrix3.columns(side, along, forward);
      final palmWorld = restMat.transformed(Vector3(0, 0.09, 0.015));
      final gripOrigin =
          Vector3(-0.184 * height, 0.541 * height, 0) + palmWorld;

      // Local offset in gripL space for a hand vertex; compute its world rest position
      // so both upperL (origin=0, rest=I) and gripL (origin=gripOrigin, rest=restMat)
      // bind to the exact same world point!
      final localGrip = Vector3(0.03, -0.05, 0.02);
      final worldPt = restMat.transformed(localGrip) + gripOrigin;

      final weld = Uint16List.fromList([0, 1, 2]);
      final uv = Uint16List.fromList([0, 0, 1, 0, 0, 1]);
      final indices = Uint16List.fromList([0, 1, 2]);
      // v0: 2-bone DQS (0.5 upperL + 0.5 gripL) -> _arm[0] == 1
      // v1: 1-bone LBS (1.0 gripL) at same point
      // v2: 1-bone LBS (1.0 upperL) shifted for non-degenerate triangle
      final spans = Uint8List.fromList([2, 1, 1]);
      final bones = Uint8List.fromList([0, 1, 1, 0]);
      final bind = Float32List.fromList([
        worldPt.x * 0.5,
        worldPt.y * 0.5,
        worldPt.z * 0.5,
        0.5,
        localGrip.x * 0.5,
        localGrip.y * 0.5,
        localGrip.z * 0.5,
        0.5,
        localGrip.x,
        localGrip.y,
        localGrip.z,
        1.0,
        worldPt.x + 0.1,
        worldPt.y,
        worldPt.z,
        1.0,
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
        'joints': ['upperL', 'gripL'],
        'counts': [3],
        'colors': [0xFFFFFF],
      });
      final rig = RigParser.parse(headerJson: rigJson, binary: rigBin);

      // Key 0: body at rest (upperL = I, gripL = [restMat | gripOrigin])
      // Key 1: whole body rotated +90 deg around Z: Rz90 * [M | t]
      final rz90 = Matrix3.rotationZ(math.pi / 2);
      final gripRot1 = rz90.multiplied(restMat);
      final gripOrg1 = rz90.transformed(gripOrigin);

      List<double> packMat(Matrix3 r, Vector3 t) => [
            r.entry(0, 0),
            r.entry(0, 1),
            r.entry(0, 2),
            t.x,
            r.entry(1, 0),
            r.entry(1, 1),
            r.entry(1, 2),
            t.y,
            r.entry(2, 0),
            r.entry(2, 1),
            r.entry(2, 2),
            t.z,
          ];

      final good = Float32List.fromList([
        ...packMat(Matrix3.identity(), Vector3.zero()),
        ...packMat(restMat, gripOrigin),
        ...packMat(rz90, Vector3.zero()),
        ...packMat(gripRot1, gripOrg1),
      ]);
      final depth = Float32List.fromList([0.0, 1.0]);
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

      final clip = Ttf1Parser.parseClip(
        buildSyntheticTtf1(
          header: {
            'rig': 'body-grip-female',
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
        ),
      );

      final engine = SkinningEngine(clip: clip, rig: rig)..pose(0);
      // At rest (frame 0), DQS v0 must equal LBS v1 == worldPt.
      expect(engine.points[0], closeTo(engine.points[3], 1e-4));
      expect(engine.points[1], closeTo(engine.points[4], 1e-4));
      expect(engine.points[2], closeTo(engine.points[5], 1e-4));

      // Under rigid +90 deg Z rotation (frame 1), DQS v0 must still equal LBS v1.
      engine.pose(1);
      final expected1 = rz90.transformed(worldPt);
      expect(engine.points[0], closeTo(expected1.x, 1e-4));
      expect(engine.points[1], closeTo(expected1.y, 1e-4));
      expect(engine.points[2], closeTo(expected1.z, 1e-4));
      expect(engine.points[0], closeTo(engine.points[3], 1e-4));
      expect(engine.points[1], closeTo(engine.points[4], 1e-4));
      expect(engine.points[2], closeTo(engine.points[5], 1e-4));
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
    test(
        'PlaybackEngine advances clock, blends forms, and respects reduced motion',
        () {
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
