import 'dart:convert';
import 'dart:math' as math;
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

import '../../tool/eval/occlusion_validator.dart';
import '../test_helpers.dart';

({ExerciseRig rig, String sha256Hex}) _buildCustomRig({
  required List<double> skinPoints,
  required List<int> weld,
  required List<int> indices,
  List<int>? uv,
}) {
  final skinCount = skinPoints.length ~/ 3;
  final drawnCount = weld.length;
  assert(
    uv == null || uv.length == drawnCount * 2,
    'uv length must equal drawnCount * 2',
  );
  final weldList = Uint16List.fromList(weld);
  final uvList =
      uv != null ? Uint16List.fromList(uv) : Uint16List(drawnCount * 2);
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
  int color = 0xD4D4D4,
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
    'colors': [color],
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
        'sorts body and equipment in fine back-to-front bucket order and maps bodyDepth via weld',
        () {
      // Two front-facing body triangles:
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

      // Two equipment triangles placed 2 cm behind the far and near body
      // triangles (-1.22 vs -1.20, and +1.18 vs +1.20): 1024-bucket sorting
      // resolves 2 cm separation into distinct back-to-front buckets.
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

      // Expect 4 interleaved draw calls back-to-front:
      // 1. farEq (-1.22) -> solid vertices 3, 4, 5
      // 2. farBody (-1.20) -> body indices [0, 1, 2]
      // 3. nearEq (+1.18) -> solid vertices 0, 1, 2
      // 4. nearBody (+1.20) -> body indices [3, 4, 5]
      expect(order.drawCalls, hasLength(4));
      expect(
        () => order.drawCalls.add(
          RenderDrawCall(isBody: true, indices: Uint16List(0)),
        ),
        throwsUnsupportedError,
      );
      expect(order.drawCalls[0].isBody, isFalse);
      expect(order.drawCalls[0].indices, orderedEquals([3, 4, 5]));
      expect(order.drawCalls[1].isBody, isTrue);
      expect(order.drawCalls[1].indices, orderedEquals([0, 1, 2]));
      expect(order.drawCalls[2].isBody, isFalse);
      expect(order.drawCalls[2].indices, orderedEquals([0, 1, 2]));
      expect(order.drawCalls[3].isBody, isTrue);
      expect(order.drawCalls[3].indices, orderedEquals([3, 4, 5]));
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

    test('merges contiguous single-layer buckets into minimal draw calls', () {
      // Three body triangles across widely separated depths with no intervening
      // equipment, followed by two solid triangles across separated depths.
      final rig = _buildCustomRig(
        skinPoints: [
          0, 0, -0.9, 0.3, 0, -0.9, 0, 0.3, -0.9, // far
          0, 0, 0.0, 0.3, 0, 0.0, 0, 0.3, 0.0, // mid
          0, 0, -0.4, 0.3, 0, -0.4, 0, 0.3, -0.4, // between far and mid
        ],
        weld: [0, 1, 2, 3, 4, 5, 6, 7, 8],
        indices: [0, 1, 2, 3, 4, 5, 6, 7, 8],
      );
      final eq = _buildCustomEquipment(
        positions: [
          0, 0, 0.8, 0.3, 0, 0.8, 0, 0.3, 0.8, // nearer solid
          0, 0, 0.4, 0.3, 0, 0.4, 0, 0.3, 0.4, // farther solid
        ],
        indices: [0, 1, 2, 3, 4, 5],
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
      expect(
        order.drawCalls[0].indices,
        orderedEquals([0, 1, 2, 6, 7, 8, 3, 4, 5]),
      );
      expect(order.drawCalls[1].isBody, isFalse);
      expect(
        order.drawCalls[1].indices,
        orderedEquals([3, 4, 5, 0, 1, 2]),
      );
    });

    test(
        'equipment 5 cm behind body sorts strictly before body with zero OcclusionValidator bleed',
        () {
      final rig = _buildCustomRig(
        skinPoints: [
          -0.45, -0.45, 0.15, //
          0.45, -0.45, 0.15, //
          0.0, 0.45, 0.15, //
        ],
        weld: [0, 1, 2],
        indices: [0, 1, 2],
      );
      final eq = _buildCustomEquipment(
        positions: [
          -0.35, -0.35, 0.10, //
          0.35, -0.35, 0.10, //
          0.0, 0.35, 0.10, //
        ],
        indices: [0, 1, 2],
      );
      final scene = _makeScene(
        builtRig: rig,
        equipment: [
          RenderEquipmentInstance(mesh: eq, transform: EquipmentTransform()),
        ],
      );

      final renderer = CanvasExerciseRenderer();
      final order = renderer.inspectDrawOrder(const Size(160, 160), scene);

      expect(order.drawCalls, hasLength(2));
      expect(order.drawCalls[0].isBody, isFalse);
      expect(order.drawCalls[1].isBody, isTrue);

      final evalResult = OcclusionValidator().evaluateDrawOrder(order);
      expect(evalResult.coveredPixels, greaterThan(100));
      expect(evalResult.bodyEquipmentWrongPixels, 0);
    });

    test(
        'interleaved back-equipment, body, and front-equipment emits exact 3-run order',
        () {
      final rig = _buildCustomRig(
        skinPoints: [
          -0.4, -0.4, 0.0, //
          0.4, -0.4, 0.0, //
          0.0, 0.4, 0.0, //
        ],
        weld: [0, 1, 2],
        indices: [0, 1, 2],
      );
      final backEq = _buildCustomEquipment(
        positions: [
          -0.4, -0.4, -0.20, //
          0.4, -0.4, -0.20, //
          0.0, 0.4, -0.20, //
        ],
        indices: [0, 1, 2],
      );
      final frontEq = _buildCustomEquipment(
        positions: [
          -0.3, -0.3, 0.20, //
          0.3, -0.3, 0.20, //
          0.0, 0.3, 0.20, //
        ],
        indices: [0, 1, 2],
      );
      final scene = _makeScene(
        builtRig: rig,
        equipment: [
          RenderEquipmentInstance(
            mesh: frontEq,
            transform: EquipmentTransform(),
          ),
          RenderEquipmentInstance(
            mesh: backEq,
            transform: EquipmentTransform(),
          ),
        ],
      );

      final renderer = CanvasExerciseRenderer();
      final order = renderer.inspectDrawOrder(const Size(300, 300), scene);

      expect(order.drawCalls, hasLength(3));
      expect(order.drawCalls[0].isBody, isFalse);
      expect(order.drawCalls[0].indices, orderedEquals([3, 4, 5]));
      expect(order.drawCalls[1].isBody, isTrue);
      expect(order.drawCalls[1].indices, orderedEquals([0, 1, 2]));
      expect(order.drawCalls[2].isBody, isFalse);
      expect(order.drawCalls[2].indices, orderedEquals([0, 1, 2]));
    });

    test(
        'degenerate flat-depth (minZ == maxZ) and zero-equipment scenes render safely without NaN or index errors',
        () {
      // Flat depth: all body and equipment vertices lie at z = 0.0.
      final rig = _buildCustomRig(
        skinPoints: [
          -0.4, -0.4, 0.0, //
          0.4, -0.4, 0.0, //
          0.0, 0.4, 0.0, //
        ],
        weld: [0, 1, 2],
        indices: [0, 1, 2],
      );
      final flatEq = _buildCustomEquipment(
        positions: [
          -0.2, -0.2, 0.0, //
          0.2, -0.2, 0.0, //
          0.0, 0.2, 0.0, //
        ],
        indices: [0, 1, 2],
      );

      final renderer = CanvasExerciseRenderer();

      final flatScene = _makeScene(
        builtRig: rig,
        equipment: [
          RenderEquipmentInstance(
            mesh: flatEq,
            transform: EquipmentTransform(),
          ),
        ],
      );
      final flatOrder = renderer.inspectDrawOrder(
        const Size(200, 200),
        flatScene,
      );
      expect(flatOrder.bodyDepth.every((d) => d.isFinite), isTrue);
      expect(flatOrder.solidDepth.every((d) => d.isFinite), isTrue);
      expect(flatOrder.drawCalls, hasLength(2));
      expect(flatOrder.drawCalls[0].isBody, isTrue);
      expect(flatOrder.drawCalls[1].isBody, isFalse);

      final rec1 = ui.PictureRecorder();
      renderer.render(ui.Canvas(rec1), const Size(200, 200), flatScene);
      rec1.endRecording().dispose();

      // Zero-equipment scene after a scene that had equipment must not leak
      // stale solid counts into drawCalls.
      final zeroEqScene = _makeScene(builtRig: rig);
      final zeroOrder =
          renderer.inspectDrawOrder(const Size(200, 200), zeroEqScene);
      expect(zeroOrder.solidXY, isEmpty);
      expect(zeroOrder.drawCalls, hasLength(1));
      expect(zeroOrder.drawCalls.single.isBody, isTrue);

      final rec2 = ui.PictureRecorder();
      renderer.render(ui.Canvas(rec2), const Size(200, 200), zeroEqScene);
      rec2.endRecording().dispose();

      // All vertices behind camera (cw <= 0) must fall back cleanly without NaN.
      final behindRig = _buildCustomRig(
        skinPoints: [
          -0.4, -0.4, 20.0, //
          0.4, -0.4, 20.0, //
          0.0, 0.4, 20.0, //
        ],
        weld: [0, 1, 2],
        indices: [0, 1, 2],
      );
      final behindScene = _makeScene(builtRig: behindRig);
      final behindOrder =
          renderer.inspectDrawOrder(const Size(200, 200), behindScene);
      expect(behindOrder.bodyDepth.every((d) => d.isFinite), isTrue);

      final rec3 = ui.PictureRecorder();
      renderer.render(ui.Canvas(rec3), const Size(200, 200), behindScene);
      rec3.endRecording().dispose();
    });

    test('render() and inspectDrawOrder() emit identical interleaved draw runs',
        () async {
      // Back equipment (bright red) at z = -0.30, body at z = 0.0, and front
      // equipment (bright green) at z = +0.30 centered on the viewport.
      final rig = _buildCustomRig(
        skinPoints: [
          -0.6, -0.6, 0.0, //
          0.6, -0.6, 0.0, //
          0.0, 0.6, 0.0, //
        ],
        weld: [0, 1, 2],
        indices: [0, 1, 2],
      );
      final backEq = _buildCustomEquipment(
        positions: [
          -0.7, -0.7, -0.30, //
          0.7, -0.7, -0.30, //
          0.0, 0.7, -0.30, //
        ],
        indices: [0, 1, 2],
        color: 0xFF0000,
      );
      final frontEq = _buildCustomEquipment(
        positions: [
          -0.25, -0.25, 0.30, //
          0.25, -0.25, 0.30, //
          0.0, 0.25, 0.30, //
        ],
        indices: [0, 1, 2],
        color: 0x00FF00,
      );
      final scene = _makeScene(
        builtRig: rig,
        equipment: [
          RenderEquipmentInstance(
            mesh: frontEq,
            transform: EquipmentTransform(),
          ),
          RenderEquipmentInstance(
            mesh: backEq,
            transform: EquipmentTransform(),
          ),
        ],
      );

      final renderer = CanvasExerciseRenderer();
      final orderBefore =
          renderer.inspectDrawOrder(const Size(200, 200), scene);

      final recorder = ui.PictureRecorder();
      renderer.render(ui.Canvas(recorder), const Size(200, 200), scene);
      final picture = recorder.endRecording();
      final image = await picture.toImage(200, 200);
      final bytes = await image.toByteData();
      picture.dispose();
      image.dispose();

      final orderAfter = renderer.inspectDrawOrder(const Size(200, 200), scene);
      expect(orderAfter.drawCalls.length, orderBefore.drawCalls.length);
      for (var i = 0; i < orderBefore.drawCalls.length; i++) {
        expect(orderAfter.drawCalls[i].isBody, orderBefore.drawCalls[i].isBody);
        expect(
          orderAfter.drawCalls[i].indices,
          orderedEquals(orderBefore.drawCalls[i].indices),
        );
      }

      // Center pixel (100, 100) is covered by frontEq (green) -> body -> backEq.
      final rgba = bytes!.buffer.asUint8List();
      const centerIdx = (100 * 200 + 100) * 4;
      expect(rgba[centerIdx + 1], greaterThan(rgba[centerIdx] + 40));
      expect(rgba[centerIdx + 1], greaterThan(rgba[centerIdx + 2] + 40));

      // Pixel (100, 130) is below frontEq (y_world ~ -0.3) and covered by body
      // over backEq (red): body must occlude backEq rather than showing red.
      const bodyOverBackIdx = (130 * 200 + 100) * 4;
      expect(
        rgba[bodyOverBackIdx] - rgba[bodyOverBackIdx + 2],
        lessThan(25),
      );
    });

    test('validates interleaveBands constructor parameter and defaults to 128',
        () {
      expect(CanvasExerciseRenderer().interleaveBands, 128);

      for (final valid in const [1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024]) {
        expect(
          CanvasExerciseRenderer(interleaveBands: valid).interleaveBands,
          valid,
        );
      }

      for (final invalid in const [0, -1, -128, 3, 100, 127, 1025, 2048]) {
        expect(
          () => CanvasExerciseRenderer(interleaveBands: invalid),
          throwsArgumentError,
          reason: 'interleaveBands=$invalid',
        );
      }
    });

    test(
        'overlapping body and solid geometry across all depth buckets emits <= 2 * interleaveBands draw calls and preserves intra-layer 1024-bucket order',
        () {
      // 512 body triangles and 512 solid triangles interleaved across [-1, 1],
      // plus an extra pair of body triangles 4 mm apart inside the same band
      // to verify intra-layer 1024-bucket back-to-front sorting is preserved.
      const pairs = 512;
      final bodyPoints = <double>[];
      final bodyWeld = <int>[];
      final bodyIdx = <int>[];
      final solidPos = <double>[];
      final solidIdx = <int>[];

      for (var i = 0; i < pairs; i++) {
        final zBody = -1.0 + (2.0 * i) / (pairs - 1);
        final zSolid = zBody + 0.001;
        final bBase = i * 3;
        bodyPoints.addAll([
          -0.2, -0.2, zBody, //
          0.2, -0.2, zBody, //
          0.0, 0.2, zBody, //
        ]);
        bodyWeld.addAll([bBase, bBase + 1, bBase + 2]);
        bodyIdx.addAll([bBase, bBase + 1, bBase + 2]);

        solidPos.addAll([
          -0.2, -0.2, zSolid, //
          0.2, -0.2, zSolid, //
          0.0, 0.2, zSolid, //
        ]);
        solidIdx.addAll([bBase, bBase + 1, bBase + 2]);
      }

      // Add two adjacent body triangles ~4 mm apart (~2 buckets in 2.0 m span,
      // safely inside the same 8-bucket band) near z = 0.0, deliberately in
      // reverse mesh order (nearer first, farther second).
      const extraBase = pairs * 3;
      bodyPoints.addAll([
        -0.1, -0.1, 0.002, // nearer extra tri
        0.1, -0.1, 0.002, //
        0.0, 0.1, 0.002, //
        -0.1, -0.1, -0.002, // farther extra tri
        0.1, -0.1, -0.002, //
        0.0, 0.1, -0.002, //
      ]);
      for (var k = 0; k < 6; k++) {
        bodyWeld.add(extraBase + k);
        bodyIdx.add(extraBase + k);
      }

      final rig = _buildCustomRig(
        skinPoints: bodyPoints,
        weld: bodyWeld,
        indices: bodyIdx,
      );
      final eq = _buildCustomEquipment(
        positions: solidPos,
        indices: solidIdx,
      );
      final scene = _makeScene(
        builtRig: rig,
        equipment: [
          RenderEquipmentInstance(mesh: eq, transform: EquipmentTransform()),
        ],
      );

      final renderer = CanvasExerciseRenderer();
      final order = renderer.inspectDrawOrder(const Size(300, 300), scene);

      expect(order.drawCalls.length, lessThanOrEqualTo(2 * 128));
      expect(order.drawCalls.length, greaterThan(10));

      // Verify intra-layer 1024-bucket back-to-front order across all body tris
      // and all solid tris, and specifically that the farther extra tri draws
      // before the nearer extra tri inside its band.
      final bodyTriOrder = <int>[];
      var prevBodyDepth = double.infinity;
      var prevSolidDepth = double.infinity;
      for (final call in order.drawCalls) {
        final depthArr = call.isBody ? order.bodyDepth : order.solidDepth;
        for (var i = 0; i < call.indices.length; i += 3) {
          final i0 = call.indices[i];
          final i1 = call.indices[i + 1];
          final i2 = call.indices[i + 2];
          final avgDepth = (depthArr[i0] + depthArr[i1] + depthArr[i2]) / 3.0;
          // Adjacent triangles in different 1024-buckets must be non-increasing
          // within 1 bucket quantization (~2 mm).
          if (call.isBody) {
            expect(avgDepth, lessThanOrEqualTo(prevBodyDepth + 0.0025));
            prevBodyDepth = avgDepth;
            if (i0 == extraBase || i0 == extraBase + 3) {
              bodyTriOrder.add(i0);
            }
          } else {
            expect(avgDepth, lessThanOrEqualTo(prevSolidDepth + 0.0025));
            prevSolidDepth = avgDepth;
          }
        }
      }
      expect(bodyTriOrder, orderedEquals([extraBase + 3, extraBase]));

      // Custom coarser band count also caps draw calls at 2 * interleaveBands.
      final coarseOrder = CanvasExerciseRenderer(interleaveBands: 32)
          .inspectDrawOrder(const Size(300, 300), scene);
      expect(coarseOrder.drawCalls.length, lessThanOrEqualTo(2 * 32));
    });

    test(
        'body and solid triangles separated by 2 cm over a 2.0 m depth span interleave without band bleed',
        () {
      // Depth span = 2.0 m (z from -1.0 to +1.0) via small corner anchors.
      // At z = -0.37 (non-aligned depth), place back equipment (-0.39), body
      // (-0.37), and front equipment (-0.35), each separated by 2.0 cm.
      final rig = _buildCustomRig(
        skinPoints: [
          -0.9, -0.9, -1.0, -0.8, -0.9, -1.0, -0.9, -0.8, -1.0, // far anchor
          0.8, 0.8, 1.0, 0.9, 0.8, 1.0, 0.8, 0.9, 1.0, // near anchor
          -0.45, -0.45, -0.37, 0.45, -0.45, -0.37, 0.0, 0.45, -0.37, // center
        ],
        weld: [0, 1, 2, 3, 4, 5, 6, 7, 8],
        indices: [0, 1, 2, 3, 4, 5, 6, 7, 8],
      );
      final backEq = _buildCustomEquipment(
        positions: [
          -0.5, -0.5, -0.39, //
          0.5, -0.5, -0.39, //
          0.0, 0.5, -0.39, //
        ],
        indices: [0, 1, 2],
      );
      final frontEq = _buildCustomEquipment(
        positions: [
          -0.25, -0.25, -0.35, //
          0.25, -0.25, -0.35, //
          0.0, 0.25, -0.35, //
        ],
        indices: [0, 1, 2],
      );
      final scene = _makeScene(
        builtRig: rig,
        equipment: [
          RenderEquipmentInstance(
            mesh: frontEq,
            transform: EquipmentTransform(),
          ),
          RenderEquipmentInstance(
            mesh: backEq,
            transform: EquipmentTransform(),
          ),
        ],
      );

      final renderer = CanvasExerciseRenderer();
      final order = renderer.inspectDrawOrder(const Size(200, 200), scene);
      final evalResult = OcclusionValidator().evaluateDrawOrder(order);

      expect(evalResult.coveredPixels, greaterThan(100));
      expect(evalResult.bodyEquipmentWrongPixels, 0);
    });

    test(
        'render() with compacted Vertices.raw works with/without skinImage, single-run bodyweight, and multi-run interleaved scenes',
        () async {
      // Build a non-uniform 4x4 skin texture: left half dark red, right half bright blue.
      final texRec = ui.PictureRecorder();
      ui.Canvas(texRec)
        ..drawRect(
          const Rect.fromLTWH(0, 0, 2, 4),
          Paint()..color = const Color(0xFF802020),
        )
        ..drawRect(
          const Rect.fromLTWH(2, 0, 2, 4),
          Paint()..color = const Color(0xFF4080FF),
        );
      final texPic = texRec.endRecording();
      final skinImage = await texPic.toImage(4, 4);
      texPic.dispose();

      try {
        final rig = _buildCustomRig(
          skinPoints: [
            -0.6, -0.6, 0.0, // 0: bottom-left
            0.6, -0.6, 0.0, // 1: bottom-right
            0.6, 0.6, 0.0, // 2: top-right
            -0.6, 0.6, 0.0, // 3: top-left
          ],
          weld: [0, 1, 2, 3],
          uv: [
            0, 65535, // 0: left-bottom
            65535, 65535, // 1: right-bottom
            65535, 0, // 2: right-top
            0, 0, // 3: left-top
          ],
          // Start from vertex 1 so compacted vertex indices differ from source
          // vertex indices (1->0, 2->1, 3->2, 0->3) while sharing vertices 1 & 3.
          indices: [1, 2, 3, 1, 3, 0],
        );
        final backEq = _buildCustomEquipment(
          positions: [
            -0.7, -0.7, -0.30, //
            0.7, -0.7, -0.30, //
            0.0, 0.7, -0.30, //
          ],
          indices: [0, 1, 2],
          color: 0xFF0000,
        );
        final frontEq = _buildCustomEquipment(
          positions: [
            -0.25, -0.25, 0.30, //
            0.25, -0.25, 0.30, //
            0.0, 0.25, 0.30, //
          ],
          indices: [0, 1, 2],
          color: 0x00FF00,
        );

        final renderer = CanvasExerciseRenderer();
        final clip = _buildIdentityClip(rig.rig, rig.sha256Hex);
        final skin = SkinningEngine(clip: clip, rig: rig.rig)..pose(0);
        final camera = OrbitCamera()
          ..show(clip.header.camera!, clip.header.bounds);

        for (final activeSkin in [null, skinImage]) {
          // 1. Single-run bodyweight scene (no equipment)
          final bodyweightScene = RenderSceneData(
            skin: skin,
            camera: camera,
            equipment: const [],
            paintWeights: Float32List(rig.rig.skinVertexCount),
            theme: ExerciseTheme.softBlue,
            accent: const Color(0xFFFF5A4E),
            isMistakeHighlight: false,
            skinImage: activeSkin,
          );
          final bwOrder =
              renderer.inspectDrawOrder(const Size(120, 120), bodyweightScene);
          expect(bwOrder.drawCalls, hasLength(1));
          expect(bwOrder.drawCalls.single.isBody, isTrue);

          final bwRec = ui.PictureRecorder();
          renderer.render(
            ui.Canvas(bwRec),
            const Size(120, 120),
            bodyweightScene,
          );
          final bwPic = bwRec.endRecording();
          final bwImg = await bwPic.toImage(120, 120);
          final bwBytes = await bwImg.toByteData();
          bwPic.dispose();
          bwImg.dispose();

          final bwRgba = bwBytes!.buffer.asUint8List();
          const bwTopLeftIdx = (35 * 120 + 40) * 4;
          const bwBottomRightIdx = (85 * 120 + 80) * 4;
          if (activeSkin == null) {
            expect(
              (bwRgba[bwTopLeftIdx] - bwRgba[bwTopLeftIdx + 2]).abs(),
              lessThan(25),
            );
            expect(
              (bwRgba[bwBottomRightIdx] - bwRgba[bwBottomRightIdx + 2]).abs(),
              lessThan(25),
            );
          } else {
            // Left half samples dark red, right half samples bright blue.
            expect(
              bwRgba[bwTopLeftIdx],
              greaterThan(bwRgba[bwTopLeftIdx + 2] + 20),
            );
            expect(
              bwRgba[bwBottomRightIdx + 2],
              greaterThan(bwRgba[bwBottomRightIdx] + 40),
            );
            expect(
              bwRgba[bwBottomRightIdx + 2],
              greaterThan(bwRgba[bwTopLeftIdx + 2] + 60),
            );
          }

          // 2. Multi-run interleaved scene
          final multiScene = RenderSceneData(
            skin: skin,
            camera: camera,
            equipment: [
              RenderEquipmentInstance(
                mesh: frontEq,
                transform: EquipmentTransform(),
              ),
              RenderEquipmentInstance(
                mesh: backEq,
                transform: EquipmentTransform(),
              ),
            ],
            paintWeights: Float32List(rig.rig.skinVertexCount),
            theme: ExerciseTheme.softBlue,
            accent: const Color(0xFFFF5A4E),
            isMistakeHighlight: false,
            skinImage: activeSkin,
          );
          final multiOrderBefore =
              renderer.inspectDrawOrder(const Size(200, 200), multiScene);
          expect(multiOrderBefore.drawCalls, hasLength(3));

          final rec = ui.PictureRecorder();
          renderer.render(ui.Canvas(rec), const Size(200, 200), multiScene);
          final pic = rec.endRecording();
          final img = await pic.toImage(200, 200);
          final bytes = await img.toByteData();
          pic.dispose();
          img.dispose();

          final multiOrderAfter =
              renderer.inspectDrawOrder(const Size(200, 200), multiScene);
          expect(
            multiOrderAfter.drawCalls.length,
            multiOrderBefore.drawCalls.length,
          );
          for (var i = 0; i < multiOrderBefore.drawCalls.length; i++) {
            expect(
              multiOrderAfter.drawCalls[i].isBody,
              multiOrderBefore.drawCalls[i].isBody,
            );
            expect(
              multiOrderAfter.drawCalls[i].indices,
              orderedEquals(multiOrderBefore.drawCalls[i].indices),
            );
          }

          final rgba = bytes!.buffer.asUint8List();
          const centerIdx = (100 * 200 + 100) * 4;
          expect(rgba[centerIdx + 1], greaterThan(rgba[centerIdx] + 40));
          expect(rgba[centerIdx + 1], greaterThan(rgba[centerIdx + 2] + 40));

          const bodyLeftOverBackIdx = (135 * 200 + 70) * 4;
          const bodyRightOverBackIdx = (135 * 200 + 130) * 4;
          if (activeSkin == null) {
            expect(
              rgba[bodyLeftOverBackIdx] - rgba[bodyLeftOverBackIdx + 2],
              lessThan(25),
            );
            expect(
              rgba[bodyRightOverBackIdx] - rgba[bodyRightOverBackIdx + 2],
              lessThan(25),
            );
          } else {
            expect(
              rgba[bodyLeftOverBackIdx],
              greaterThan(rgba[bodyLeftOverBackIdx + 2] + 20),
            );
            expect(
              rgba[bodyRightOverBackIdx + 2],
              greaterThan(rgba[bodyRightOverBackIdx] + 40),
            );
          }
        }
      } finally {
        skinImage.dispose();
      }
    });

    test('static sRGB LUTs match math.pow reference within <= 1/255', () {
      double refSrgbToLinear(double c) => c <= 0.04045
          ? c / 12.92
          : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

      double refLinearToSrgb(double c) => c <= 0.0031308
          ? c * 12.92
          : 1.055 * math.pow(c, 1.0 / 2.4).toDouble() - 0.055;

      for (var byte = 0; byte <= 255; byte++) {
        final actual = CanvasExerciseRenderer.srgbByteToLinear(byte);
        final expected = refSrgbToLinear(byte / 255.0);
        expect(actual, closeTo(expected, 1e-12), reason: 'byte=$byte');
      }

      const samples = 10000;
      for (var i = 0; i <= samples; i++) {
        final x = i / samples;
        final actualByte = CanvasExerciseRenderer.linearToSrgbByte(x);
        final expected = refLinearToSrgb(x);
        expect(actualByte, inInclusiveRange(0, 255));
        expect(
          (actualByte / 255.0 - expected).abs(),
          lessThanOrEqualTo(1.0 / 255.0 + 1e-12),
          reason: 'x=$x actualByte=$actualByte expected=$expected',
        );
      }

      // Clamping & NaN/Inf safety
      expect(CanvasExerciseRenderer.srgbByteToLinear(-1), 0.0);
      expect(CanvasExerciseRenderer.srgbByteToLinear(256), 1.0);
      expect(CanvasExerciseRenderer.linearToSrgbByte(-0.5), 0);
      expect(CanvasExerciseRenderer.linearToSrgbByte(0), 0);
      expect(CanvasExerciseRenderer.linearToSrgbByte(1), 255);
      expect(CanvasExerciseRenderer.linearToSrgbByte(1.5), 255);
      expect(CanvasExerciseRenderer.linearToSrgbByte(double.infinity), 255);
      expect(
        CanvasExerciseRenderer.linearToSrgbByte(double.negativeInfinity),
        0,
      );
      expect(CanvasExerciseRenderer.linearToSrgbByte(double.nan), 0);
    });
  });
}
