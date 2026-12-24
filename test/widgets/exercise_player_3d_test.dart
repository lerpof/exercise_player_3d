import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/hit_tester.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart' as vmath;

import '../test_helpers.dart';

void main() {
  final synRig = buildSyntheticRig();
  final synEq = buildSyntheticEquipment();
  final synClip = buildSyntheticClip(
    rigHash: synRig.sha256Hex,
    prop: 'bar-heavy',
  );

  MemoryExerciseDataSource createDataSource() {
    return MemoryExerciseDataSource(
      clips: {'barbell-bench-press-male': synClip},
      rigs: {'body-grip-male': (json: synRig.json, bin: synRig.bin)},
      equipment: {'bar-heavy': synEq},
      skins: {ExerciseSex.male: Uint8List(0)},
    );
  }

  group('ExerciseHitTester', () {
    test('picks muscle group 1 when tapping triangle center', () {
      final clip = Ttf1Parser.parseClip(synClip);
      final rig = RigParser.parse(headerJson: synRig.json, binary: synRig.bin);
      final skin = SkinningEngine(clip: clip, rig: rig)..pose(0);

      // Triangle is (0,0,0), (1,0,0), (0,1,0) -> centroid (0.33, 0.33, 0)
      final camera = OrbitCamera()
        ..show(
          ClipFraming(
            center: vmath.Vector3(0.33, 0.33, 0),
            from: vmath.Vector3(0, 0, 1),
            height: 2,
            width: 2,
          ),
          null,
        );

      const viewport = Size(400, 400);
      final vp = camera.viewProjectionMatrix(1);
      final projected = ExerciseHitTester.projectPoint(
        vmath.Vector3(0.33, 0.33, 0),
        vp,
        viewport,
      );
      expect(projected, isNotNull);

      final hit = ExerciseHitTester.pickMuscle(
        localPosition: projected!,
        viewportSize: viewport,
        camera: camera,
        skin: skin,
      );
      // In synthetic clip, counts = [0, 3], so triangle 0 belongs to muscle group 1.
      expect(hit, 1);

      // Tapping far corner misses -> 0
      final miss = ExerciseHitTester.pickMuscle(
        localPosition: const Offset(2, 2),
        viewportSize: viewport,
        camera: camera,
        skin: skin,
      );
      expect(miss, 0);
    });
  });

  group('ExercisePlayer3D widget', () {
    testWidgets('loads scene, fires onReady, supports controller & gestures', (
      tester,
    ) async {
      ExerciseClip? readyClip;
      int? tappedMuscle;
      final controller = ExercisePlayerController(playing: false);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 300,
              height: 300,
              child: ExercisePlayer3D(
                dataSource: createDataSource(),
                exerciseId: 'barbell-bench-press',
                controller: controller,
                onReady: (clip) => readyClip = clip,
                onMuscle: (muscle) => tappedMuscle = muscle,
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(readyClip, isNotNull);
      expect(controller.isReady, isTrue);
      expect(controller.frameCount, 2);

      // Seek via controller
      controller.seek(1);
      await tester.pump();
      expect(controller.frame, 1);

      // Orbit drag & tap gesture
      final finder = find.byType(ExercisePlayer3D);
      await tester.drag(finder, const Offset(40, -20));
      await tester.pump();
      await tester.tap(finder);
      await tester.pump();
      expect(tappedMuscle, isNotNull);

      // Reset camera via controller
      controller
        ..selectMuscle(1)
        ..resetCamera();
      await tester.pump();
      expect(controller.selectedMuscle, 1);

      controller.dispose();
    });

    testWidgets('renders error state and invokes onError for missing clip', (
      tester,
    ) async {
      Object? capturedError;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ExercisePlayer3D(
            dataSource: MemoryExerciseDataSource(),
            exerciseId: 'does-not-exist',
            onError: (err, _) => capturedError = err,
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(capturedError, isA<ExerciseDataException>());
      expect(find.textContaining('Unable to load exercise'), findsOneWidget);
    });
  });
}
