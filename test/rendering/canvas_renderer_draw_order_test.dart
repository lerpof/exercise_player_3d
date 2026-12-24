import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/equipment_solver.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/canvas_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart';

import '../test_helpers.dart';

({ExerciseRig rig, String sha256Hex}) _buildCustomRig({
  required List<double> skinPoints,
  required List<int> weld,
  required List<int> indices,
}) {
  final skinCount = skinPoints.length ~/ 3;
  final drawnCount = weld.length;
  final weldList = Uint16List.fromList(weld);
  final uvList = Uint16List(drawnCount * 2);
  final idxList = Uint16List.fromList(indices);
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

  addSection('weld', weldList, align: 2);
  addSection('uv', uvList, align: 2);
  addSection('indices', idxList, align: 2);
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

ExerciseClip _buildIdentityClip(ExerciseRig rig, String rigHash) {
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
        'height': 2.0,
        'width': 2.0,
      },
      'layout': layout,
    },
    payload: builder.toBytes(),
  );
  return Ttf1Parser.parseClip(bytes);
}

ExerciseEquipment _buildCustomEquipment({
  required List<double> positions,
  required List<int> indices,
}) {
  final vertCount = positions.length ~/ 3;
  final pos = Float32List.fromList(positions);
  final nrm = Float32List(vertCount * 3);
  for (var i = 0; i < vertCount; i++) {
    nrm[i * 3 + 2] = 1.0;
  }
  final idx = Uint16List.fromList(indices);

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

  addSection('positions', pos);
  addSection('normals', nrm);
  addSection('indices', idx, align: 2);

  final bin = builder.toBytes();
  final jsonStr = jsonEncode({
    'layout': layout,
    'counts': [indices.length],
    'colors': [0xD4D4D4],
  });
  return EquipmentParser.parse(headerJson: jsonStr, binary: bin);
}

RenderSceneData _makeScene({
  required ({ExerciseRig rig, String sha256Hex}) builtRig,
  List<RenderEquipmentInstance> equipment = const [],
}) {
  final rig = builtRig.rig;
  final clip = _buildIdentityClip(rig, builtRig.sha256Hex);
  final skin = SkinningEngine(clip: clip, rig: rig)..pose(0);
  final camera = OrbitCamera()..show(clip.header.camera!, clip.header.bounds);
  return RenderSceneData(
    skin: skin,
    camera: camera,
    equipment: equipment,
    paintWeights: Float32List(rig.skinVertexCount),
    theme: ExerciseTheme.softBlue,
    accent: const Color(0xFFFF5A4E),
    isMistakeHighlight: false,
  );
}

void main() {
  group('CanvasExerciseRenderer.inspectDrawOrder', () {
    test('returns empty draw order for zero or negative viewport sizes', () {
      final rig = _buildCustomRig(
        skinPoints: [0, 0, 0, 0.5, 0, 0, 0, 0.5, 0],
        weld: [0, 1, 2],
        indices: [0, 1, 2],
      );
      final scene = _makeScene(builtRig: rig);
      final renderer = CanvasExerciseRenderer();

      for (final badSize in const [
        Size.zero,
        Size(0, 200),
        Size(200, 0),
        Size(-10, 200),
        Size(200, -10),
      ]) {
        final order = renderer.inspectDrawOrder(badSize, scene);
        expect(order.drawCalls, isEmpty, reason: 'size=$badSize');
        expect(order.bodyXY, isEmpty, reason: 'size=$badSize');
        expect(order.bodyDepth, isEmpty, reason: 'size=$badSize');
        expect(order.solidXY, isEmpty, reason: 'size=$badSize');
        expect(order.solidDepth, isEmpty, reason: 'size=$badSize');
        expect(order.solidVertexInstanceIds, isEmpty, reason: 'size=$badSize');
      }
    });

    test(
        'preserves exact 16-band ordering with body drawn before solids per band and maps bodyDepth via weld',
        () {
      // Two front-facing body triangles in distinct bands:
      // - Far triangle at z = -1.2 (v0, v1, v2)
      // - Near triangle at z = +1.2 (v3, v4, v5)
      // Drawn vertices include a welded duplicate of v0 at drawn index 6 to
      // verify bodyDepth maps through skin.weld.
      final rig = _buildCustomRig(
        skinPoints: [
          0, 0, -1.2, // 0 (far)
          0.5, 0, -1.2, // 1
          0, 0.5, -1.2, // 2
          0, 0, 1.2, // 3 (near)
          0.5, 0, 1.2, // 4
          0, 0.5, 1.2, // 5
        ],
        weld: [0, 1, 2, 3, 4, 5, 0],
        indices: [
          0, 1, 2, // far body tri
          3, 4, 5, // near body tri
        ],
      );

      // Two equipment triangles in the same two bands as the body triangles.
      // Put farEq slightly farther (-1.22) than far body (-1.2) within the
      // same 0.3125m band: body must STILL precede solid within the band.
      final farEq = _buildCustomEquipment(
        positions: [
          0, 0, -1.22, //
          0.4, 0, -1.22, //
          0, 0.4, -1.22, //
        ],
        indices: [0, 1, 2],
      );
      final nearEq = _buildCustomEquipment(
        positions: [
          0, 0, 1.18, //
          0.4, 0, 1.18, //
          0, 0.4, 1.18, //
        ],
        indices: [0, 1, 2],
      );

      final scene = _makeScene(
        builtRig: rig,
        equipment: [
          RenderEquipmentInstance(
            mesh: nearEq,
            transform: EquipmentTransform(),
          ),
          RenderEquipmentInstance(
            mesh: farEq,
            transform: EquipmentTransform(),
          ),
        ],
      );

      final renderer = CanvasExerciseRenderer();
      final order = renderer.inspectDrawOrder(const Size(400, 400), scene);

      expect(order.bodyXY.length, 7 * 2);
      expect(order.bodyDepth.length, 7);
      // Welded duplicate vertex 6 shares exact XY and depth with vertex 0.
      expect(order.bodyDepth[6], equals(order.bodyDepth[0]));
      expect(order.bodyXY[12], equals(order.bodyXY[0]));
      expect(order.bodyXY[13], equals(order.bodyXY[1]));
      // Far vertex (z = -1.2) has larger clip-space depth than near vertex (z = +1.2).
      expect(order.bodyDepth[0], greaterThan(order.bodyDepth[3]));

      // Expect 4 draw calls back-to-front:
      // 1. Far band body (indices [0, 1, 2])
      // 2. Far band solid (farEq -> vertices 3, 4, 5)
      // 3. Near band body (indices [3, 4, 5])
      // 4. Near band solid (nearEq -> vertices 0, 1, 2)
      expect(order.drawCalls, hasLength(4));
      expect(
        () => order.drawCalls.add(
          RenderDrawCall(isBody: true, indices: Uint16List(0)),
        ),
        throwsUnsupportedError,
      );
      expect(order.drawCalls[0].isBody, isTrue);
      expect(order.drawCalls[0].indices, orderedEquals([0, 1, 2]));
      expect(order.drawCalls[1].isBody, isFalse);
      expect(order.drawCalls[1].indices, orderedEquals([3, 4, 5]));
      expect(order.drawCalls[2].isBody, isTrue);
      expect(order.drawCalls[2].indices, orderedEquals([3, 4, 5]));
      expect(order.drawCalls[3].isBody, isFalse);
      expect(order.drawCalls[3].indices, orderedEquals([0, 1, 2]));
    });

    test(
        'solidVertexInstanceIds maps vertices across multiple equipment instances and skips invisible ones',
        () {
      final rig = _buildCustomRig(
        skinPoints: [0, 0, 0, 0.5, 0, 0, 0, 0.5, 0],
        weld: [0, 1, 2],
        indices: [0, 1, 2],
      );
      final eq0 = _buildCustomEquipment(
        positions: [
          0, 0, 0.2, //
          0.3, 0, 0.2, //
          0, 0.3, 0.2, //
        ],
        indices: [0, 1, 2],
      );
      final eq1Hidden = _buildCustomEquipment(
        positions: [
          0, 0, 0.1, //
          0.3, 0, 0.1, //
          0, 0.3, 0.1, //
        ],
        indices: [0, 1, 2],
      );
      final eq2 = _buildCustomEquipment(
        positions: [
          -0.2, 0, -0.5, //
          0.2, 0, -0.5, //
          0, 0.3, -0.5, //
          0.2, 0.3, -0.5, //
        ],
        indices: [0, 1, 2],
      );

      final scene = _makeScene(
        builtRig: rig,
        equipment: [
          RenderEquipmentInstance(
            mesh: eq0,
            transform: EquipmentTransform(),
          ),
          RenderEquipmentInstance(
            mesh: eq1Hidden,
            transform: EquipmentTransform(visible: false),
          ),
          RenderEquipmentInstance(
            mesh: eq2,
            transform: EquipmentTransform(),
          ),
        ],
      );

      final renderer = CanvasExerciseRenderer();
      final order = renderer.inspectDrawOrder(const Size(300, 300), scene);

      expect(order.solidXY.length, (3 + 4) * 2);
      expect(order.solidDepth.length, 7);
      expect(
        order.solidVertexInstanceIds,
        orderedEquals([0, 0, 0, 2, 2, 2, 2]),
      );
    });

    test('excludes backface-culled body and solid triangles from drawCalls',
        () {
      // Body: tri 0 is front-facing (CCW from +Z), tri 1 is back-facing (CW).
      final rig = _buildCustomRig(
        skinPoints: [
          0, 0, 0, // 0
          0.5, 0, 0, // 1
          0, 0.5, 0, // 2
          0, 0, 0.1, // 3
          0, 0.5, 0.1, // 4
          0.5, 0, 0.1, // 5
        ],
        weld: [0, 1, 2, 3, 4, 5],
        indices: [
          0, 1, 2, // front-facing
          3, 4, 5, // back-facing
        ],
      );

      // Equipment: tri 0 is back-facing, tri 1 is front-facing.
      final eq = _buildCustomEquipment(
        positions: [
          0, 0, 0.2, // 0
          0, 0.4, 0.2, // 1
          0.4, 0, 0.2, // 2
          -0.4, 0, 0.2, // 3
          0, 0, 0.2, // 4
          -0.2, 0.4, 0.2, // 5
        ],
        indices: [
          0, 1, 2, // back-facing
          3, 4, 5, // front-facing
        ],
      );

      final scene = _makeScene(
        builtRig: rig,
        equipment: [
          RenderEquipmentInstance(mesh: eq, transform: EquipmentTransform()),
        ],
      );

      final renderer = CanvasExerciseRenderer();
      final order = renderer.inspectDrawOrder(const Size(300, 300), scene);

      expect(order.drawCalls, hasLength(2));
      expect(order.drawCalls[0].isBody, isTrue);
      expect(order.drawCalls[0].indices, orderedEquals([0, 1, 2]));
      expect(order.drawCalls[1].isBody, isFalse);
      expect(order.drawCalls[1].indices, orderedEquals([3, 4, 5]));
    });

    test('returns independent snapshots and stays compatible with render()',
        () {
      final rig = _buildCustomRig(
        skinPoints: [0, 0, 0, 0.5, 0, 0, 0, 0.5, 0],
        weld: [0, 1, 2],
        indices: [0, 1, 2],
      );
      final eq = _buildCustomEquipment(
        positions: [0, 0, 0.5, 0.4, 0, 0.5, 0, 0.4, 0.5],
        indices: [0, 1, 2],
      );
      final scene = _makeScene(
        builtRig: rig,
        equipment: [
          RenderEquipmentInstance(mesh: eq, transform: EquipmentTransform()),
        ],
      );

      final renderer = CanvasExerciseRenderer();
      final first = renderer.inspectDrawOrder(const Size(200, 200), scene);
      final firstBodyX0 = first.bodyXY[0];
      final firstSolidDepth0 = first.solidDepth[0];
      final firstIndices = List<int>.from(first.drawCalls.first.indices);

      // Move equipment closer and inspect at a different viewport size, plus
      // run render() to ensure shared internal buffers do not mutate `first`.
      scene.equipment.first.transform.position.setFrom(Vector3(0.2, 0, 1));
      final second = renderer.inspectDrawOrder(const Size(400, 400), scene);

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      renderer.render(canvas, const Size(400, 400), scene);
      recorder.endRecording().dispose();

      expect(first.bodyXY[0], equals(firstBodyX0));
      expect(first.solidDepth[0], equals(firstSolidDepth0));
      expect(first.drawCalls.first.indices, orderedEquals(firstIndices));
      expect(second.bodyXY[0], isNot(equals(firstBodyX0)));
      expect(second.solidDepth[0], lessThan(firstSolidDepth0));
    });
  });
}
