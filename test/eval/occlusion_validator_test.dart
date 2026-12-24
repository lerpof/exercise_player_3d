import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/canvas_renderer.dart';
import 'package:exercise_player_3d/src/rendering/scene_assembler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart';

import '../../tool/eval/animation_validator.dart';
import '../../tool/eval/occlusion_validator.dart';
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

ExerciseClip _buildClip({
  required ExerciseRig rig,
  required String rigHash,
  required List<double> cameraFrom,
  double cameraExtent = 1.2,
  String? stationary,
  List<List<Object>>? pieces,
  List<double>? boundsMin,
  List<double>? boundsMax,
}) {
  final depth = Float32List.fromList([0.0, 0.25, 0.5, 0.75]);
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
        'from': cameraFrom,
        'height': cameraExtent,
        'width': cameraExtent,
      },
      if (boundsMin != null && boundsMax != null)
        'bounds': [boundsMin, boundsMax],
      if (stationary != null) 'stationary': stationary,
      if (pieces != null) 'pieces': pieces,
      'layout': layout,
    },
    payload: builder.toBytes(),
  );
  return Ttf1Parser.parseClip(bytes);
}

({SkinningEngine skin, SceneAssembler assembler}) _assembleScene({
  required List<double> bodyPoints,
  required List<int> bodyIndices,
  required List<double> cameraFrom,
  double cameraExtent = 1.2,
  Map<String, ExerciseEquipment> equipment = const {},
  String? stationary,
  List<List<Object>>? pieces,
}) {
  final builtRig = _buildCustomRig(
    skinPoints: bodyPoints,
    weld: List<int>.generate(bodyPoints.length ~/ 3, (i) => i),
    indices: bodyIndices,
  );
  final clip = _buildClip(
    rig: builtRig.rig,
    rigHash: builtRig.sha256Hex,
    cameraFrom: cameraFrom,
    cameraExtent: cameraExtent,
    stationary: stationary,
    pieces: pieces,
  );
  final assets = ExerciseSceneAssets(
    clip: clip,
    rig: builtRig.rig,
    equipment: equipment,
    skinBytes: Uint8List(0),
  );
  final skin = SkinningEngine(clip: clip, rig: builtRig.rig);
  final assembler = SceneAssembler(assets: assets, skin: skin);
  return (skin: skin, assembler: assembler);
}

void main() {
  group('OcclusionViewpoint', () {
    test('tryParse resolves all preset labels and rejects unknown values', () {
      expect(
        OcclusionViewpoint.tryParse('default'),
        OcclusionViewpoint.defaultView,
      );
      expect(OcclusionViewpoint.tryParse('front'), OcclusionViewpoint.front);
      expect(
        OcclusionViewpoint.tryParse('orbit+90'),
        OcclusionViewpoint.orbitPlus90,
      );
      expect(
        OcclusionViewpoint.tryParse('orbit-90'),
        OcclusionViewpoint.orbitMinus90,
      );
      expect(OcclusionViewpoint.tryParse('defaultView'), isNull);
      expect(OcclusionViewpoint.tryParse('orbitPlus90'), isNull);
      expect(OcclusionViewpoint.tryParse('unknown'), isNull);
      expect(OcclusionViewpoint.tryParse(null), isNull);
    });

    test('applyToCamera matches OrbitCamera show + drag math', () {
      final framing = ClipFraming(
        center: Vector3.zero(),
        from: Vector3(1, 0.2, 1),
        height: 2,
        width: 2,
      );
      final camera = OrbitCamera();
      final reference = OrbitCamera();

      // front -> yaw = 0°
      OcclusionViewpoint.front.applyToCamera(camera, framing: framing);
      camera.place(1);
      reference
        ..show(framing, null)
        ..drag(math.atan2(1, 1), 0)
        ..place(1);
      expect(camera.eye.x, closeTo(reference.eye.x, 1e-9));
      expect(camera.eye.y, closeTo(reference.eye.y, 1e-9));
      expect(camera.eye.z, closeTo(reference.eye.z, 1e-9));
      expect(camera.eye.x, closeTo(0.0, 1e-6));

      // orbit+90 -> +90° from default
      OcclusionViewpoint.orbitPlus90.applyToCamera(camera, framing: framing);
      camera.place(1);
      reference
        ..show(framing, null)
        ..drag(-math.pi / 2, 0)
        ..place(1);
      expect(camera.eye.x, closeTo(reference.eye.x, 1e-9));
      expect(camera.eye.y, closeTo(reference.eye.y, 1e-9));
      expect(camera.eye.z, closeTo(reference.eye.z, 1e-9));

      // orbit-90 -> -90° from default
      OcclusionViewpoint.orbitMinus90.applyToCamera(camera, framing: framing);
      camera.place(1);
      reference
        ..show(framing, null)
        ..drag(math.pi / 2, 0)
        ..place(1);
      expect(camera.eye.x, closeTo(reference.eye.x, 1e-9));
      expect(camera.eye.y, closeTo(reference.eye.y, 1e-9));
      expect(camera.eye.z, closeTo(reference.eye.z, 1e-9));
    });
  });

  group('OcclusionValidator', () {
    test(
        'clean non-overlapping body + equipment scene passes with zero anomalies',
        () {
      // Equipment triangle above (y in [0.25, 0.55]), body triangle below
      // (y in [-0.55, -0.25]), so they stay separated from every viewpoint.
      final eq = _buildCustomEquipment(
        positions: [
          -0.3, 0.25, 0.0, //
          0.3, 0.25, 0.0, //
          0.0, 0.55, 0.0, //
        ],
        indices: [0, 1, 2],
      );
      final scene = _assembleScene(
        bodyPoints: [
          -0.3, -0.55, 0.0, //
          0.3, -0.55, 0.0, //
          0.0, -0.25, 0.0, //
        ],
        bodyIndices: [0, 1, 2],
        cameraFrom: [0, 0, 1],
        equipment: {'eq': eq},
        stationary: 'eq',
      );

      final validator = OcclusionValidator();
      final anomalies = validator.validateMode(
        skin: scene.skin,
        assembler: scene.assembler,
        mode: 'good',
      );
      expect(anomalies, isEmpty);
    });

    test('zero-equipment clip passes cleanly in O(1)', () {
      final scene = _assembleScene(
        bodyPoints: [
          -0.4, -0.4, 0.05, //
          0.4, -0.4, 0.05, //
          0.0, 0.4, 0.05, //
          -0.4, -0.4, -0.05, //
          0.4, -0.4, -0.05, //
          0.0, 0.4, -0.05, //
        ],
        // Two overlapping body triangles; body-over-body must be ignored and
        // empty equipment short-circuits immediately.
        bodyIndices: [0, 1, 2, 3, 4, 5],
        cameraFrom: [0, 0, 1],
      );

      expect(scene.assembler.instances, isEmpty);
      final validator = OcclusionValidator();
      final anomalies = validator.validateMode(
        skin: scene.skin,
        assembler: scene.assembler,
        mode: 'good',
      );
      expect(anomalies, isEmpty);

      final inspected = validator.inspectFrame(
        skin: scene.skin,
        assembler: scene.assembler,
        frame: 0,
      );
      expect(inspected.coveredPixels, 0);
      expect(inspected.mask, isEmpty);
    });

    test('inspectFrame guards 0-frame clips before calling skin.pose', () {
      final builtRig = _buildCustomRig(
        skinPoints: [0, 0, 0, 0.5, 0, 0, 0, 0.5, 0],
        weld: [0, 1, 2],
        indices: [0, 1, 2],
      );
      final eq = _buildCustomEquipment(
        positions: [0, 0, 0.1, 0.3, 0, 0.1, 0, 0.3, 0.1],
        indices: [0, 1, 2],
      );
      final depth = Float32List(0);
      final good = Float32List.fromList([
        1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, //
        1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, //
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
      final clip = Ttf1Parser.parseClip(
        buildSyntheticTtf1(
          header: <String, Object?>{
            'rig': 'test-rig',
            'rigHash': builtRig.sha256Hex,
            'fps': 30,
            'steps': [
              [0],
            ],
            'paths': {'good': 'good'},
            'counts': [3],
            'colors': [0xBDC6C7],
            'stationary': 'eq',
            'layout': layout,
          },
          payload: builder.toBytes(),
        ),
      );
      final skin = SkinningEngine(clip: clip, rig: builtRig.rig);
      final assembler = SceneAssembler(
        assets: ExerciseSceneAssets(
          clip: clip,
          rig: builtRig.rig,
          equipment: {'eq': eq},
          skinBytes: Uint8List(0),
        ),
        skin: skin,
      );
      final validator = OcclusionValidator(rasterWidth: 80, rasterHeight: 60);
      final res = validator.inspectFrame(
        skin: skin,
        assembler: assembler,
        frame: 0,
        viewpoint: OcclusionViewpoint.front,
      );
      expect(res.width, 80);
      expect(res.height, 60);
      expect(res.viewpoint, OcclusionViewpoint.front);
      expect(res.coveredPixels, 0);
      expect(res.bodyEquipmentWrongPixels, 0);
      expect(res.equipmentSelfWrongPixels, 0);
      expect(res.mask, isEmpty);
    });

    test(
        'tilted body whose avgZ sorts behind equipment triggers bodyEquipmentOcclusion with accurate pixel mask',
        () {
      // Camera looks from +Z toward origin.
      // Equipment sits flat at z = 0.0 (avgZ = 0.0).
      // Tilted body triangle has avgZ = (-0.30 - 0.30 + 0.30) / 3 = -0.10
      // (farther than equipment, so painter's algorithm draws body first and
      // equipment second), while its upper apex and center (0, 0) reach
      // z = +0.086 m (in front of equipment by > 0.015 m), causing genuine bleed.
      final eq = _buildCustomEquipment(
        positions: [
          -0.45, -0.45, 0.0, //
          0.45, -0.45, 0.0, //
          0.0, 0.45, 0.0, //
        ],
        indices: [0, 1, 2],
      );
      final scene = _assembleScene(
        bodyPoints: [
          -0.40, -0.45, -0.30, //
          0.40, -0.45, -0.30, //
          0.0, 0.25, 0.30, //
        ],
        bodyIndices: [0, 1, 2],
        cameraFrom: [0, 0, 1],
        equipment: {'eq': eq},
        stationary: 'eq',
      );

      final validator = OcclusionValidator();
      final anomalies = validator.validateMode(
        skin: scene.skin,
        assembler: scene.assembler,
        mode: 'good',
      );

      expect(anomalies, hasLength(1));
      final anomaly = anomalies.single;
      expect(anomaly.kind, AnomalyKind.bodyEquipmentOcclusion);
      expect(anomaly.severity, AnomalySeverity.error);
      expect(anomaly.viewpoint, 'default');
      expect(anomaly.detail, isNot(contains('view=')));
      expect(anomaly.metric, greaterThanOrEqualTo(0.015));

      final frameResult = validator.inspectFrame(
        skin: scene.skin,
        assembler: scene.assembler,
        frame: 0,
        targetKind: AnomalyKind.bodyEquipmentOcclusion,
      );
      expect(frameResult.width, OcclusionValidator.defaultResolution);
      expect(frameResult.height, OcclusionValidator.defaultResolution);
      expect(frameResult.bodyEquipmentWrongPixels, greaterThanOrEqualTo(8));
      expect(frameResult.equipmentSelfWrongPixels, 0);

      // Center of overlapping triangle (80, 80) must be marked in the mask,
      // while corner background pixel (0, 0) must remain 0.
      final centerIdx = 80 * frameResult.width + 80;
      expect(frameResult.mask[centerIdx], isNot(0));
      expect(frameResult.mask[0], 0);
      final markedCount = frameResult.mask.where((v) => v != 0).length;
      expect(markedCount, frameResult.bodyEquipmentWrongPixels);
    });

    test(
        'overlapping equipment triangles sorted in wrong order trigger equipmentSelfOcclusion',
        () {
      // Body triangle off to the side so it does not overlap equipment.
      // Sub-8cm equipment triangles (all edges <= 0.072 m so EquipmentSubdivider
      // leaves them intact) framed tightly at 0.10 m camera extent:
      // - Tri A (tilted): avgZ = (+0.025 + 0.025 - 0.020) / 3 = +0.010 (closer avgZ)
      // - Tri B (flat):   avgZ = 0.0 (farther avgZ)
      // Painter's algorithm sorts Tri B before Tri A, while Tri A's top apex
      // sits at z = -0.020 (behind Tri B by > 0.015 m).
      final eq = _buildCustomEquipment(
        positions: [
          // Tri A (0,1,2)
          -0.025, -0.025, 0.025, //
          0.025, -0.025, 0.025, //
          0.0, 0.025, -0.020, //
          // Tri B (3,4,5)
          -0.015, 0.002, 0.0, //
          0.015, 0.002, 0.0, //
          0.0, 0.023, 0.0, //
        ],
        indices: [0, 1, 2, 3, 4, 5],
      );
      final scene = _assembleScene(
        bodyPoints: [
          -0.045, -0.045, 0.0, //
          -0.035, -0.045, 0.0, //
          -0.040, -0.035, 0.0, //
        ],
        bodyIndices: [0, 1, 2],
        cameraFrom: [0, 0, 1],
        cameraExtent: 0.10,
        equipment: {'eq': eq},
        stationary: 'eq',
      );

      final validator = OcclusionValidator(
        viewpoints: [OcclusionViewpoint.defaultView],
      );
      final anomalies = validator.validateMode(
        skin: scene.skin,
        assembler: scene.assembler,
        mode: 'good',
      );

      expect(anomalies, hasLength(1));
      final anomaly = anomalies.single;
      expect(anomaly.kind, AnomalyKind.equipmentSelfOcclusion);
      expect(anomaly.viewpoint, 'default');
      expect(anomaly.affectedCount, greaterThanOrEqualTo(8));

      final frameResult = validator.inspectFrame(
        skin: scene.skin,
        assembler: scene.assembler,
        frame: 0,
        targetKind: AnomalyKind.equipmentSelfOcclusion,
      );
      expect(frameResult.equipmentSelfWrongPixels, greaterThanOrEqualTo(8));
      expect(
        frameResult.mask.where((v) => v != 0).length,
        frameResult.equipmentSelfWrongPixels,
      );
    });

    test(
        'angle-dependent bleed hidden from default camera is caught by front and orbit viewpoints',
        () {
      // Default camera looks from +X (side view), where both z = 0 (equipment) and
      // z = -1.2 * y (body) project onto zero-area lines, so defaultView
      // sees no overlap. From `front` (yaw 0°, looking along +Z), body has
      // avgZ = -0.08 < 0.0 (drawn before equipment), while its lower apex sits at
      // z = +0.36 in front of the equipment at z = 0.0, causing genuine bleed.
      final eq = _buildCustomEquipment(
        positions: [
          -0.45, -0.45, 0.0, //
          0.45, -0.45, 0.0, //
          0.0, 0.45, 0.0, //
        ],
        indices: [0, 1, 2],
      );
      final scene = _assembleScene(
        bodyPoints: [
          -0.30, 0.25, -0.30, //
          0.0, -0.30, 0.36, //
          0.30, 0.25, -0.30, //
        ],
        bodyIndices: [0, 1, 2],
        cameraFrom: [1, 0, 0],
        equipment: {'eq': eq},
        stationary: 'eq',
      );

      // Clean from default view alone.
      final defaultOnly = OcclusionValidator(
        viewpoints: [OcclusionViewpoint.defaultView],
      );
      expect(
        defaultOnly.validateMode(
          skin: scene.skin,
          assembler: scene.assembler,
          mode: 'good',
        ),
        isEmpty,
      );

      // Caught when front viewpoint is included.
      final allViews = OcclusionValidator();
      final anomalies = allViews.validateMode(
        skin: scene.skin,
        assembler: scene.assembler,
        mode: 'good',
      );
      expect(anomalies, hasLength(1));
      expect(anomalies.single.kind, AnomalyKind.bodyEquipmentOcclusion);
      expect(anomalies.single.viewpoint, 'front');
    });

    test(
        'angle-dependent bleed hidden from default front view is caught by orbit+90 viewpoint',
        () {
      // Default camera looks from +Z (yaw 0°).
      // Equipment lies at x = 0.0 (YZ plane, facing +X) and body lies on
      // x = -0.7 * y: from front (+Z) both project to zero-area lines, and from
      // orbit-90 (-X) both are back-facing, while from orbit+90 (+X) body
      // has avgX = -0.1517 < 0.0 (drawn before equipment) with its lower tip at
      // x = +0.175 in front of equipment.
      final eq = _buildCustomEquipment(
        positions: [
          0.0, -0.45, 0.45, //
          0.0, -0.45, -0.45, //
          0.0, 0.45, 0.0, //
        ],
        indices: [0, 1, 2],
      );
      final scene = _assembleScene(
        bodyPoints: [
          -0.315, 0.45, 0.35, //
          0.175, -0.25, 0.0, //
          -0.315, 0.45, -0.35, //
        ],
        bodyIndices: [0, 1, 2],
        cameraFrom: [0, 0, 1],
        equipment: {'eq': eq},
        stationary: 'eq',
      );

      final allViews = OcclusionValidator();
      final anomalies = allViews.validateMode(
        skin: scene.skin,
        assembler: scene.assembler,
        mode: 'good',
      );
      expect(anomalies, hasLength(1));
      expect(anomalies.single.kind, AnomalyKind.bodyEquipmentOcclusion);
      expect(anomalies.single.viewpoint, 'orbit+90');
    });

    test(
        'minimum wrong-pixel floor filters tiny sub-threshold overlaps in evaluateDrawOrder',
        () {
      // Draw a 2x2 pixel body triangle at z=1.0, then a 2x2 equipment triangle
      // at z=2.0 (only 4 pixels wrong < occlusionMinWrongPixels=8).
      final order = RenderDrawOrder(
        bodyXY: Float32List.fromList([0, 0, 0, 3, 3, 0]),
        bodyDepth: Float32List.fromList([1.0, 1.0, 1.0]),
        solidXY: Float32List.fromList([0, 0, 0, 3, 3, 0]),
        solidDepth: Float32List.fromList([2.0, 2.0, 2.0]),
        solidVertexInstanceIds: Int32List.fromList([0, 0, 0]),
        drawCalls: [
          RenderDrawCall(isBody: true, indices: Uint16List.fromList([0, 1, 2])),
          RenderDrawCall(
            isBody: false,
            indices: Uint16List.fromList([0, 1, 2]),
          ),
        ],
      );

      final validator = OcclusionValidator();
      final res = validator.evaluateDrawOrder(order);
      expect(res.coveredPixels, greaterThan(0));
      expect(res.coveredPixels, lessThan(8));
      expect(res.bodyEquipmentWrongPixels, res.coveredPixels);
      // Ratio is 1.0, but pixel count < 8 so classify produces no anomaly.
      expect(
        validator.classifyFrameResult(res, mode: 'good', frame: 0),
        isEmpty,
      );
    });

    test(
        'supports non-square raster dimensions, buildMask false, and scratch buffer reset',
        () {
      final validator = OcclusionValidator(rasterWidth: 120, rasterHeight: 80);
      final order = RenderDrawOrder(
        bodyXY: Float32List.fromList([10, 10, 10, 75, 110, 10]),
        bodyDepth: Float32List.fromList([1.0, 1.0, 1.0]),
        solidXY: Float32List.fromList([10, 10, 10, 75, 110, 10]),
        solidDepth: Float32List.fromList([2.0, 2.0, 2.0]),
        solidVertexInstanceIds: Int32List.fromList([0, 0, 0]),
        drawCalls: [
          RenderDrawCall(isBody: true, indices: Uint16List.fromList([0, 1, 2])),
          RenderDrawCall(
            isBody: false,
            indices: Uint16List.fromList([0, 1, 2]),
          ),
        ],
      );

      final unmasked = validator.evaluateDrawOrder(order, buildMask: false);
      expect(unmasked.width, 120);
      expect(unmasked.height, 80);
      expect(unmasked.bodyEquipmentWrongPixels, greaterThan(100));
      expect(unmasked.mask, isEmpty);

      final masked = validator.evaluateDrawOrder(order);
      expect(masked.mask.length, 120 * 80);
      expect(
        masked.mask.where((v) => v != 0).length,
        masked.bodyEquipmentWrongPixels,
      );
      expect(
        masked.bodyEquipmentWrongPixels,
        unmasked.bodyEquipmentWrongPixels,
      );

      // Reusing the same validator on an empty draw order must clear scratch buffers.
      final emptyOrder = RenderDrawOrder(
        bodyXY: Float32List(0),
        bodyDepth: Float32List(0),
        solidXY: Float32List(0),
        solidDepth: Float32List(0),
        solidVertexInstanceIds: Int32List(0),
        drawCalls: const [],
      );
      final cleared = validator.evaluateDrawOrder(emptyOrder);
      expect(cleared.coveredPixels, 0);
      expect(cleared.bodyEquipmentWrongPixels, 0);
    });

    test(
        'occlusionDepthEpsilonMeters filters sub-1.5cm depth differences and validateClip handles zero-equipment',
        () {
      // Body at z=1.00, equipment at z=1.01 (1cm < 0.015m epsilon).
      final withinEpsilon = RenderDrawOrder(
        bodyXY: Float32List.fromList([0, 0, 0, 40, 40, 0]),
        bodyDepth: Float32List.fromList([1.00, 1.00, 1.00]),
        solidXY: Float32List.fromList([0, 0, 0, 40, 40, 0]),
        solidDepth: Float32List.fromList([1.01, 1.01, 1.01]),
        solidVertexInstanceIds: Int32List.fromList([0, 0, 0]),
        drawCalls: [
          RenderDrawCall(isBody: true, indices: Uint16List.fromList([0, 1, 2])),
          RenderDrawCall(
            isBody: false,
            indices: Uint16List.fromList([0, 1, 2]),
          ),
        ],
      );
      final validator = OcclusionValidator();
      final epsResult = validator.evaluateDrawOrder(withinEpsilon);
      expect(epsResult.coveredPixels, greaterThan(100));
      expect(epsResult.bodyEquipmentWrongPixels, 0);

      // validateClip on zero-equipment scene returns empty list per mode.
      final zeroEqScene = _assembleScene(
        bodyPoints: [0, 0, 0, 0.5, 0, 0, 0, 0.5, 0],
        bodyIndices: [0, 1, 2],
        cameraFrom: [0, 0, 1],
      );
      final clipMap = validator.validateClip(
        skin: zeroEqScene.skin,
        assembler: zeroEqScene.assembler,
      );
      expect(clipMap.keys, ['good']);
      expect(clipMap['good'], isEmpty);
    });
  });
}
