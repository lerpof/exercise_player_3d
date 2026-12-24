import 'dart:convert';
import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/eval/animation_validator.dart';
import '../../tool/eval/eval_report.dart';
import '../test_helpers.dart';

({ExerciseClip clip, ExerciseRig rig, SkinningEngine skin}) _buildTestSkin({
  double triangleScale = 1.0,
  List<double>? depthFrames,
  List<List<double>>? goodJointTranslations,
  Map<String, List<List<double>>>? extraModeTranslations,
  Map<String, List<double>>? extraSections,
  List<double>? goodBar,
  List<double>? goodParts,
  List<double>? goodRigid,
  String? prop,
  List<String> propJoints = const [],
  List<String> rigidNames = const [],
  List<List<Object>>? parts,
  List<List<Object>>? pieces,
  List<List<double>>? bounds,
}) {
  // 3 vertices: v0=(0,0,0) bone 0, v1=(scale,0,0) bone 0, v2=(0,scale,0) bone 1.
  const joints = ['pelvis', 'upperL'];
  final weld = Uint16List.fromList([0, 1, 2]);
  final uv = Uint16List.fromList([0, 0, 65535, 0, 32768, 65535]);
  final indices = Uint16List.fromList([0, 1, 2]);
  final spans = Uint8List.fromList([1, 1, 1]);
  final bones = Uint8List.fromList([0, 0, 1]);
  final bind = Float32List.fromList([
    0,
    0,
    0,
    1,
    triangleScale,
    0,
    0,
    1,
    0,
    triangleScale,
    0,
    1,
  ]);

  final rigBuilder = BytesBuilder();
  final rigLayout = <String, List<int>>{};
  void addRigSection(String name, TypedData data, {int align = 4}) {
    final rem = rigBuilder.length % align;
    if (rem != 0) rigBuilder.add(Uint8List(align - rem));
    final off = rigBuilder.length;
    final raw = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    rigBuilder.add(raw);
    rigLayout[name] = [off, raw.length];
  }

  addRigSection('weld', weld, align: 2);
  addRigSection('uv', uv, align: 2);
  addRigSection('indices', indices, align: 2);
  addRigSection('spans', spans, align: 1);
  addRigSection('bones', bones, align: 1);
  addRigSection('bind', bind);

  final rigBin = rigBuilder.toBytes();
  final rigHash = RigParser.computeSha256(rigBin);
  final rigJson = jsonEncode({
    'layout': rigLayout,
    'joints': joints,
    'counts': [3],
    'colors': [0xBDC6C7],
  });
  final rig = RigParser.parse(
    headerJson: rigJson,
    binary: rigBin,
    expectedSha256: rigHash,
  );

  Float32List packPath(List<List<double>> poses) {
    // poses: each entry is [j0x, j0y, j0z, j1x, j1y, j1z]
    final out = Float32List(poses.length * 2 * 12);
    for (var p = 0; p < poses.length; p++) {
      for (var j = 0; j < 2; j++) {
        final base = (p * 2 + j) * 12;
        out[base + 0] = 1;
        out[base + 5] = 1;
        out[base + 10] = 1;
        out[base + 3] = poses[p][j * 3];
        out[base + 7] = poses[p][j * 3 + 1];
        out[base + 11] = poses[p][j * 3 + 2];
      }
    }
    return out;
  }

  final depth = Float32List.fromList(depthFrames ?? [0.0, 0.5, 1.0]);
  final goodPoses = goodJointTranslations ??
      [
        [0, 0, 0, 0, 0, 0],
        [0, 0.1, 0, 0, 0.1, 0],
      ];

  final clipBuilder = BytesBuilder();
  final clipLayout = <String, List<int>>{};
  void addClipSection(String name, TypedData data, {int align = 4}) {
    final rem = clipBuilder.length % align;
    if (rem != 0) clipBuilder.add(Uint8List(align - rem));
    final off = clipBuilder.length;
    final raw = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    clipBuilder.add(raw);
    clipLayout[name] = [off, raw.length];
  }

  addClipSection('depth', depth);
  addClipSection('good', packPath(goodPoses));
  if (goodBar != null) {
    addClipSection('goodBar', Float32List.fromList(goodBar));
  }
  if (goodParts != null) {
    addClipSection('goodParts', Float32List.fromList(goodParts));
  }
  if (goodRigid != null) {
    addClipSection('goodRigid', Float32List.fromList(goodRigid));
  }

  final pathsHeader = <String, String>{'good': 'good'};
  if (extraModeTranslations != null) {
    for (final entry in extraModeTranslations.entries) {
      addClipSection(entry.key, packPath(entry.value));
      pathsHeader[entry.key] = entry.key;
    }
  }
  if (extraSections != null) {
    for (final entry in extraSections.entries) {
      addClipSection(entry.key, Float32List.fromList(entry.value));
    }
  }

  final clipBytes = buildSyntheticTtf1(
    header: <String, Object?>{
      'rig': 'body-grip-male',
      'rigHash': rigHash,
      'fps': 30,
      'steps': [
        [0],
      ],
      'paths': pathsHeader,
      'counts': [3],
      'colors': [0xBDC6C7],
      'bounds': bounds ??
          [
            [-1.0, -0.5, -1.0],
            [1.5, 2.0, 1.0],
          ],
      if (prop != null) 'prop': prop,
      if (propJoints.isNotEmpty) 'propJoints': propJoints,
      if (rigidNames.isNotEmpty) 'rigid': rigidNames,
      if (parts != null) 'parts': parts,
      if (pieces != null) 'pieces': pieces,
      'layout': clipLayout,
    },
    payload: clipBuilder.toBytes(),
  );

  final clip = Ttf1Parser.parseClip(clipBytes);
  final skin = SkinningEngine(clip: clip, rig: rig);
  return (clip: clip, rig: rig, skin: skin);
}

void main() {
  group('AnimationValidator', () {
    test('clean synthetic clip passes across good and mistake modes', () {
      final setup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 0.5, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 0.1, 0, 0, 0.1, 0],
        ],
        extraModeTranslations: {
          'flare': [
            [0, 0, 0, 0, 0, 0],
            [0.05, 0.1, 0, 0.05, 0.1, 0],
          ],
        },
        extraSections: {
          'flareBar': [0, 0.5, 0, 0.05, 0.6, 0],
          'flareRigid': [
            0,
            0.5,
            0,
            0,
            0,
            0,
            1,
            0.05,
            0.6,
            0,
            0,
            0,
            0,
            1,
          ],
          'flareParts': [
            0,
            0,
            0,
            0,
            0.5,
            0,
            0.05,
            0.1,
            0,
            0.05,
            0.6,
            0,
          ],
        },
        prop: 'bar',
        goodBar: [0, 0.5, 0, 0, 0.6, 0],
        rigidNames: ['lever'],
        goodRigid: [
          0,
          0.5,
          0,
          0,
          0,
          0,
          1,
          0,
          0.6,
          0,
          0,
          0,
          0,
          1,
        ],
        parts: [
          [0, 0.04, 0.04, 0xFF0000],
        ],
        goodParts: [
          0,
          0,
          0,
          0,
          0.5,
          0,
          0,
          0.1,
          0,
          0,
          0.6,
          0,
        ],
      );

      const validator = AnimationValidator();
      final result = validator.validate(
        setup.skin,
        exerciseId: 'bench-press',
        sex: 'male',
      );

      expect(result.passed, isTrue);
      expect(result.hasErrors, isFalse);
      expect(result.hasWarnings, isFalse);
      expect(result.worstSeverity, isNull);
      expect(result.worstFrame, isNull);
      expect(result.anomalies, isEmpty);
      expect(result.modes.keys, containsAll(['good', 'flare']));
      expect(result.modes['good']!.framesEvaluated, 3);
      expect(result.modes['flare']!.framesEvaluated, 3);

      // includeMistakes: false audits only 'good', frameStride: 2 skips odd frames.
      final goodOnly = validator.validate(
        setup.skin,
        exerciseId: 'bench-press',
        sex: 'male',
        includeMistakes: false,
        frameStride: 2,
      );
      expect(goodOnly.modes.keys, equals(['good']));
      expect(goodOnly.modes['good']!.framesEvaluated, 2);

      expect(
        () => validator.validate(setup.skin, frameStride: 0),
        throwsArgumentError,
      );
    });

    test('detects nonFinite vertices in a mistake mode and serializes cleanly',
        () {
      final setup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 0.0, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 0.1, 0, 0, 0.1, 0],
        ],
        extraModeTranslations: {
          'flare': [
            [0, 0, 0, 0, 0, 0],
            [0, 0, 0, double.nan, 0, 0],
          ],
        },
      );

      const validator = AnimationValidator();
      final result = validator.validate(
        setup.skin,
        exerciseId: 'squat',
        sex: 'female',
      );

      expect(result.passed, isFalse);
      expect(result.hasErrors, isTrue);
      expect(result.modes['good']!.passed, isTrue);

      final flare = result.modes['flare']!;
      expect(flare.worstSeverity, AnomalySeverity.error);
      expect(flare.worstFrame, 2);
      expect(
        flare.anomalies.any((a) => a.kind == AnomalyKind.nonFinite),
        isTrue,
      );

      // JSON encoding must succeed even when vertex/normal floats were NaN.
      final report = EvalReport(results: [result]);
      final jsonStr = report.toPrettyJson();
      final decoded = jsonDecode(jsonStr) as Map<String, Object?>;
      expect(decoded['summary'], isA<Map<String, Object?>>());
    });

    test('detects edgeStretch warning, ratio error, and absolute-cap error',
        () {
      // Rest edge (v0, v2) has length 0.1m.
      // Warning: stretch bone 1 by +0.2m -> 0.3m (ratio=3.0 >= 2.5, < 4.0, delta=0.2 < 0.45).
      final warnSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 0, 0, 0, 0.2, 0],
        ],
      );
      const validator = AnimationValidator();
      final warnRes = validator.validate(
        warnSetup.skin,
        exerciseId: 'ex-warn',
        sex: 'male',
      );
      final warnAnomaly = warnRes.anomalies
          .firstWhere((a) => a.kind == AnomalyKind.edgeStretch);
      expect(warnAnomaly.severity, AnomalySeverity.warning);
      expect(warnAnomaly.frame, 1);
      expect(warnAnomaly.metric, closeTo(3.0, 1e-4));

      // Ratio error: stretch bone 1 by +0.4m -> 0.5m (ratio=5.0 >= 4.0).
      final errSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 0, 0, 0, 0.4, 0],
        ],
      );
      final errRes =
          validator.validate(errSetup.skin, exerciseId: 'ex-err', sex: 'male');
      final errAnomaly =
          errRes.anomalies.firstWhere((a) => a.kind == AnomalyKind.edgeStretch);
      expect(errAnomaly.severity, AnomalySeverity.error);
      expect(errAnomaly.frame, 1);
      expect(errAnomaly.metric, closeTo(5.0, 1e-4));

      // Absolute-cap error: rest edge 1.0m stretched by +0.6m -> 1.6m (ratio=1.6 < 2.5, delta=0.6 >= 0.45).
      final absSetup = _buildTestSkin(
        depthFrames: [0.0, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 0, 0, 0, 0.6, 0],
        ],
      );
      final absRes =
          validator.validate(absSetup.skin, exerciseId: 'ex-abs', sex: 'male');
      final absAnomaly =
          absRes.anomalies.firstWhere((a) => a.kind == AnomalyKind.edgeStretch);
      expect(absAnomaly.severity, AnomalySeverity.error);
      expect(absAnomaly.metric, closeTo(0.6, 1e-4));
      expect(absAnomaly.threshold, closeTo(0.45, 1e-6));

      // Sub-centimetre crease fold: 0.0005m -> 0.005m (ratio=10x, delta=0.0045m < 0.12m)
      // must not trigger false-positive edgeStretch errors or warnings.
      final creaseSetup = _buildTestSkin(
        triangleScale: 0.0005,
        depthFrames: [0.0, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 0, 0, 0, 0.0045, 0],
        ],
      );
      final creaseRes = validator.validate(
        creaseSetup.skin,
        exerciseId: 'ex-crease',
        sex: 'female',
      );
      expect(creaseRes.passed, isTrue);
      expect(creaseRes.anomalies, isEmpty);
    });

    test('detects frameJump warning and error at exact jump frame', () {
      // Frame 0->1 moves +0.05m (clean), frame 1->2 moves +0.30m (warning >= 0.25, < 0.45).
      final warnSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 0.1, 0.7],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 0.5, 0, 0, 0.5, 0],
        ],
      );
      const validator = AnimationValidator();
      final warnRes =
          validator.validate(warnSetup.skin, exerciseId: 'jump-w', sex: 'male');
      final warnJump = warnRes.anomalies.single;
      expect(warnJump.kind, AnomalyKind.frameJump);
      expect(warnJump.severity, AnomalySeverity.warning);
      expect(warnJump.frame, 2);
      expect(warnJump.metric, closeTo(0.30, 1e-4));
      expect(warnJump.affectedCount, 3);

      // Frame 1->2 moves +0.60m (error >= 0.45).
      final errSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 0.1, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 0.6666667, 0, 0, 0.6666667, 0],
        ],
      );
      final errRes =
          validator.validate(errSetup.skin, exerciseId: 'jump-e', sex: 'male');
      final errJump = errRes.anomalies.single;
      expect(errJump.kind, AnomalyKind.frameJump);
      expect(errJump.severity, AnomalySeverity.error);
      expect(errJump.frame, 2);
      expect(errJump.metric, closeTo(0.60, 1e-3));
    });

    test('detects boundsOverflow warning and error', () {
      // Bounds max.y = 1.0. Vertex v2 starts at y=0.1.
      // Frame 1 moves all vertices +1.8m -> v2 at y=1.9 (overflow 0.9 >= 0.75 warn, < 1.5 err).
      final warnSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 0.5, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 1.8, 0, 0, 1.8, 0],
        ],
        bounds: [
          [-1, -1, -1],
          [1, 1, 1],
        ],
        // Raise frameJump thresholds so this test isolates boundsOverflow.
      );
      const validator = AnimationValidator(
        thresholds: ValidationThresholds(
          frameJumpWarnMeters: 5,
          frameJumpErrorMeters: 10,
        ),
      );
      final warnRes =
          validator.validate(warnSetup.skin, exerciseId: 'b-warn', sex: 'male');
      final warnBounds = warnRes.anomalies.single;
      expect(warnBounds.kind, AnomalyKind.boundsOverflow);
      expect(warnBounds.severity, AnomalySeverity.warning);
      expect(warnBounds.frame, 2);
      expect(warnBounds.metric, closeTo(0.9, 1e-4));

      // Frame 2 moves +2.6m -> v2 at y=2.7 (overflow 1.7 >= 1.5 error).
      final errSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 2.6, 0, 0, 2.6, 0],
        ],
        bounds: [
          [-1, -1, -1],
          [1, 1, 1],
        ],
      );
      final errRes =
          validator.validate(errSetup.skin, exerciseId: 'b-err', sex: 'male');
      final errBounds = errRes.anomalies.single;
      expect(errBounds.kind, AnomalyKind.boundsOverflow);
      expect(errBounds.severity, AnomalySeverity.error);
      expect(errBounds.metric, closeTo(1.7, 1e-4));
    });

    test('detects degenerateNormals error and warning when triangle collapses',
        () {
      // Collapse v2=(0, 0.1, 0) onto v0=(0, 0, 0) at frame 1 so triangle area = 0 and normal = (0,0,0).
      final setup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 0, 0, 0, -0.1, 0],
        ],
      );

      const errValidator = AnimationValidator();
      final errRes =
          errValidator.validate(setup.skin, exerciseId: 'norm-e', sex: 'male');
      final errNorm = errRes.anomalies
          .firstWhere((a) => a.kind == AnomalyKind.degenerateNormals);
      expect(errNorm.severity, AnomalySeverity.error);
      expect(errNorm.frame, 1);
      expect(errNorm.metric, closeTo(1.0, 1e-5));

      const warnValidator = AnimationValidator(
        thresholds: ValidationThresholds(
          normalLengthToleranceWarn: 0.5,
          normalLengthToleranceError: 1.5,
        ),
      );
      final warnRes =
          warnValidator.validate(setup.skin, exerciseId: 'norm-w', sex: 'male');
      final warnNorm = warnRes.anomalies
          .firstWhere((a) => a.kind == AnomalyKind.degenerateNormals);
      expect(warnNorm.severity, AnomalySeverity.warning);
      expect(warnNorm.frame, 1);
    });

    test(
        'detects equipmentAnomaly for bad rigid quaternion, bar, moving parts, and propJoints',
        () {
      const validator = AnimationValidator();

      // 1. Non-unit rigid quaternion (0,0,0,0) on frame 1.
      final badQuatSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 1.0],
        rigidNames: ['lever'],
        goodRigid: [
          0,
          0.5,
          0,
          0,
          0,
          0,
          1,
          0,
          0.5,
          0,
          0,
          0,
          0,
          0,
        ],
      );
      final quatRes = validator.validate(
        badQuatSetup.skin,
        exerciseId: 'eq-q',
        sex: 'male',
      );
      final quatAnomaly = quatRes.anomalies.single;
      expect(quatAnomaly.kind, AnomalyKind.equipmentAnomaly);
      expect(quatAnomaly.severity, AnomalySeverity.error);
      expect(quatAnomaly.frame, 1);

      // 2. Bar prop far outside bounds (> 2.5m margin).
      final badBarSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 1.0],
        prop: 'bar',
        goodBar: [0, 0.5, 0, 0, 6.0, 0],
      );
      final barRes = validator.validate(
        badBarSetup.skin,
        exerciseId: 'eq-bar',
        sex: 'male',
      );
      expect(barRes.anomalies.single.kind, AnomalyKind.equipmentAnomaly);
      expect(barRes.anomalies.single.frame, 1);

      // 3. Moving procedural part endpoint far outside bounds.
      final badPartSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 1.0],
        parts: [
          [0, 0.04, 0.04, 0xFF0000],
        ],
        goodParts: [
          0,
          0,
          0,
          0,
          0.5,
          0,
          0,
          0,
          0,
          0,
          8.0,
          0,
        ],
      );
      final partRes = validator.validate(
        badPartSetup.skin,
        exerciseId: 'eq-part',
        sex: 'male',
      );
      expect(partRes.anomalies.single.kind, AnomalyKind.equipmentAnomaly);
      expect(partRes.anomalies.single.frame, 1);

      // 4. propJoints held prop far outside bounds (joint 0 stays within body? Put joint 1 far out with no stretch error via separate bone? Use generous bounds margin check).
      final badHoldSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 5.0, 0, 0, 5.0, 0],
        ],
        prop: 'dumbbell',
        propJoints: ['pelvis'],
      );
      const eqOnlyValidator = AnimationValidator(
        thresholds: ValidationThresholds(
          frameJumpWarnMeters: 10,
          frameJumpErrorMeters: 20,
          boundsMarginWarnMeters: 10,
          boundsMarginErrorMeters: 20,
        ),
      );
      final holdRes = eqOnlyValidator.validate(
        badHoldSetup.skin,
        exerciseId: 'eq-hold',
        sex: 'male',
      );
      expect(holdRes.anomalies.single.kind, AnomalyKind.equipmentAnomaly);
      expect(holdRes.anomalies.single.frame, 1);

      // 5. Stationary piece with non-unit quaternion rotation.
      final badPieceSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 1.0],
        pieces: [
          ['bench', 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        ],
      );
      final pieceRes = validator.validate(
        badPieceSetup.skin,
        exerciseId: 'eq-piece',
        sex: 'male',
      );
      expect(pieceRes.anomalies.single.kind, AnomalyKind.equipmentAnomaly);
      expect(pieceRes.anomalies.single.frame, 0);

      // 6. Fixed procedural part outside bounds.
      final badFixedPartSetup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 1.0],
        parts: [
          [0, 0.04, 0.04, 0xFF0000, 0.0, 0.0, 0.0, 0.0, 7.0, 0.0],
        ],
      );
      final fixedPartRes = validator.validate(
        badFixedPartSetup.skin,
        exerciseId: 'eq-fixed-part',
        sex: 'male',
      );
      expect(fixedPartRes.anomalies.single.kind, AnomalyKind.equipmentAnomaly);
      expect(fixedPartRes.anomalies.single.frame, 0);
    });

    test(
        'nonFinite outranks higher numeric edgeStretch in worstFrame and EvalReport',
        () {
      // Frame 1 stretches edge (v0, v2) from 0.1m to 1.1m (ratio=11x error).
      // Frame 2 introduces a NaN vertex (nonFinite error, metric=1).
      final setup = _buildTestSkin(
        triangleScale: 0.1,
        depthFrames: [0.0, 0.5, 1.0],
        goodJointTranslations: [
          [0, 0, 0, 0, 0, 0],
          [0, 0, 0, 0, 1.0, 0],
          [0, 0, 0, double.nan, 1.0, 0],
        ],
      );

      const validator = AnimationValidator();
      final nonFiniteClip = validator.validate(
        setup.skin,
        exerciseId: 'nan-clip',
        sex: 'male',
      );
      expect(nonFiniteClip.modes['good']!.worstFrame, 2);
      expect(nonFiniteClip.worstFrame, 2);
      expect(nonFiniteClip.anomalies.first.kind, AnomalyKind.nonFinite);
      expect(
        nonFiniteClip.anomalies.any((a) => a.kind == AnomalyKind.edgeStretch),
        isTrue,
      );

      final stretchClip = ClipAuditResult(
        exerciseId: 'stretch-clip',
        sex: 'male',
        rigName: 'body-grip-male',
        frameCount: 3,
        modes: {
          'good': ModeAuditResult(
            mode: 'good',
            framesEvaluated: 3,
            anomalies: const [
              AnimationAnomaly(
                kind: AnomalyKind.edgeStretch,
                severity: AnomalySeverity.error,
                mode: 'good',
                frame: 1,
                metric: 8,
                threshold: 4,
                detail: 'edge(0,2) ratio=8.00x',
              ),
            ],
          ),
        },
      );
      // Normalized score: 1.35 / 0.45 = 3.0 > stretchClip's 8.0 / 4.0 = 2.0.
      final jumpClip = ClipAuditResult(
        exerciseId: 'jump-clip',
        sex: 'male',
        rigName: 'body-grip-male',
        frameCount: 3,
        modes: {
          'good': ModeAuditResult(
            mode: 'good',
            framesEvaluated: 3,
            anomalies: const [
              AnimationAnomaly(
                kind: AnomalyKind.frameJump,
                severity: AnomalySeverity.error,
                mode: 'good',
                frame: 1,
                metric: 1.35,
                threshold: 0.45,
                detail: 'vertex[0] jumped 1.350m',
              ),
            ],
          ),
        },
      );

      final report =
          EvalReport(results: [stretchClip, jumpClip, nonFiniteClip]);
      expect(
        report.results.map((r) => r.exerciseId).toList(),
        ['nan-clip', 'jump-clip', 'stretch-clip'],
      );
    });
  });

  group('EvalReport', () {
    test(
        'ranks errors before warnings before passes, computes rig rollup, and round-trips JSON + Markdown',
        () {
      final passed = ClipAuditResult(
        exerciseId: 'plank',
        sex: 'female',
        rigName: 'body-open-female',
        frameCount: 60,
        modes: {
          'good': ModeAuditResult(
            mode: 'good',
            framesEvaluated: 60,
            anomalies: const [],
          ),
        },
      );
      final warning = ClipAuditResult(
        exerciseId: 'curl',
        sex: 'male',
        rigName: 'body-grip-male',
        frameCount: 60,
        modes: {
          'good': ModeAuditResult(
            mode: 'good',
            framesEvaluated: 60,
            anomalies: const [
              AnimationAnomaly(
                kind: AnomalyKind.edgeStretch,
                severity: AnomalySeverity.warning,
                mode: 'good',
                frame: 12,
                metric: 3.1,
                threshold: 2.5,
                detail: 'edge(1,2) ratio=3.10x',
                affectedCount: 4,
              ),
            ],
          ),
        },
      );
      final smallerError = ClipAuditResult(
        exerciseId: 'squat',
        sex: 'male',
        rigName: 'body-grip-male',
        frameCount: 60,
        modes: {
          'flare': ModeAuditResult(
            mode: 'flare',
            framesEvaluated: 60,
            anomalies: const [
              AnimationAnomaly(
                kind: AnomalyKind.frameJump,
                severity: AnomalySeverity.error,
                mode: 'flare',
                frame: 8,
                metric: 0.9,
                threshold: 0.45,
                detail: 'vertex[5] jumped 0.900m',
                affectedCount: 2,
              ),
            ],
          ),
        },
      );
      final largerError = ClipAuditResult(
        exerciseId: 'bench-press',
        sex: 'female',
        rigName: 'body-grip-female',
        frameCount: 60,
        modes: {
          'good': ModeAuditResult(
            mode: 'good',
            framesEvaluated: 60,
            anomalies: const [
              AnimationAnomaly(
                kind: AnomalyKind.edgeStretch,
                severity: AnomalySeverity.error,
                mode: 'good',
                frame: 30,
                metric: 12.5,
                threshold: 4,
                detail: 'edge(10,11) ratio=12.50x',
                affectedCount: 7,
              ),
            ],
          ),
        },
      );
      final loadFailure = ClipAuditResult(
        exerciseId: 'broken',
        sex: 'male',
        rigName: 'body-grip-male',
        frameCount: 0,
        modes: const {},
        loadError: '404 Not Found',
      );

      final report = EvalReport(
        results: [passed, warning, smallerError, largerError, loadFailure],
        generatedAt: DateTime.utc(2026, 12, 24, 15, 30),
      );

      expect(report.totalClips, 5);
      expect(report.passedClips, 1);
      expect(report.warningClips, 1);
      expect(report.errorClips, 2);
      expect(report.loadErrors, 1);

      // Sorted order: errors (12.5 then 0.9 then loadError with metric 0.0), then warning, then passed.
      expect(
        report.results.map((r) => r.exerciseId).toList(),
        ['bench-press', 'squat', 'broken', 'curl', 'plank'],
      );

      expect(report.rigBreakdown['body-grip-male']!.totalClips, 3);
      expect(report.rigBreakdown['body-grip-male']!.errorClips, 1);
      expect(report.rigBreakdown['body-grip-male']!.warningClips, 1);
      expect(report.rigBreakdown['body-grip-male']!.loadErrors, 1);
      expect(report.rigBreakdown['body-open-female']!.passedClips, 1);

      // JSON round-trip.
      final decoded = jsonDecode(report.toPrettyJson()) as Map<String, Object?>;
      final restored = EvalReport.fromJson(decoded);
      expect(restored.totalClips, 5);
      expect(restored.errorClips, 2);
      expect(restored.loadErrors, 1);
      expect(restored.results.first.anomalies.first.affectedCount, 7);
      expect(restored.rigBreakdown['body-grip-female']!.errorClips, 1);

      // Markdown formatting.
      final md = report.toMarkdown(topLimit: 3);
      expect(md, contains('# Animation Self-Evaluation Report'));
      expect(md, contains('| Total Clips | 5 |'));
      expect(md, contains('| `body-grip-male` | 3 | 0 | 1 | 1 | 1 |'));
      expect(md, contains('`bench-press`'));
      expect(md, contains('Showing 3 of 4 flagged clips.'));
    });

    test(
        'AnimationAnomaly and ValidationThresholds JSON round-trip preserves viewpoint and occlusion thresholds',
        () {
      const anomaly = AnimationAnomaly(
        kind: AnomalyKind.bodyEquipmentOcclusion,
        severity: AnomalySeverity.error,
        mode: 'good',
        frame: 15,
        metric: 0.042,
        threshold: 0.015,
        detail: 'view=front body/equipment bleed',
        affectedCount: 120,
        viewpoint: 'front',
      );
      final copied = anomaly.copyWith(affectedCount: 240);
      expect(copied.viewpoint, 'front');
      expect(copied.affectedCount, 240);

      final anomalyJson = anomaly.toJson();
      expect(anomalyJson['viewpoint'], 'front');
      final restoredAnomaly = AnimationAnomaly.fromJson(anomalyJson);
      expect(restoredAnomaly.kind, AnomalyKind.bodyEquipmentOcclusion);
      expect(restoredAnomaly.viewpoint, 'front');
      expect(restoredAnomaly.affectedCount, 120);

      const noViewpoint = AnimationAnomaly(
        kind: AnomalyKind.equipmentSelfOcclusion,
        severity: AnomalySeverity.warning,
        mode: 'flare',
        frame: 0,
        metric: 0.008,
        threshold: 0.005,
        detail: 'self overlap',
      );
      expect(noViewpoint.toJson().containsKey('viewpoint'), isFalse);
      expect(AnimationAnomaly.fromJson(noViewpoint.toJson()).viewpoint, isNull);

      const customThresholds = ValidationThresholds(
        occlusionDepthEpsilonMeters: 0.025,
        occlusionMinWrongPixels: 12,
        bodyEquipmentOcclusionWarnRatio: 0.01,
        bodyEquipmentOcclusionErrorRatio: 0.03,
        equipmentSelfOcclusionWarnRatio: 0.012,
        equipmentSelfOcclusionErrorRatio: 0.04,
      );
      final restoredCustom =
          ValidationThresholds.fromJson(customThresholds.toJson());
      expect(restoredCustom.occlusionDepthEpsilonMeters, 0.025);
      expect(restoredCustom.occlusionMinWrongPixels, 12);
      expect(restoredCustom.bodyEquipmentOcclusionWarnRatio, 0.01);
      expect(restoredCustom.bodyEquipmentOcclusionErrorRatio, 0.03);
      expect(restoredCustom.equipmentSelfOcclusionWarnRatio, 0.012);
      expect(restoredCustom.equipmentSelfOcclusionErrorRatio, 0.04);

      // Legacy JSON without occlusion fields falls back to defaults.
      final restoredLegacy =
          ValidationThresholds.fromJson(const <String, Object?>{});
      expect(restoredLegacy.occlusionDepthEpsilonMeters, 0.015);
      expect(restoredLegacy.occlusionMinWrongPixels, 8);
      expect(restoredLegacy.bodyEquipmentOcclusionWarnRatio, 0.005);
      expect(restoredLegacy.bodyEquipmentOcclusionErrorRatio, 0.015);
      expect(restoredLegacy.equipmentSelfOcclusionWarnRatio, 0.005);
      expect(restoredLegacy.equipmentSelfOcclusionErrorRatio, 0.020);
    });
  });
}
