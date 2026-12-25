import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/paint_solver.dart';
import 'package:exercise_player_3d/src/engine/playback_engine.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/scene_pose_helper.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers.dart';

void main() {
  group('ScenePoseHelper', () {
    test('applyClipFraming matches PlaybackEngine.show camera view', () {
      final rigData = buildSyntheticRig();
      final clipBytes = buildSyntheticClip(rigHash: rigData.sha256Hex);
      final clip = Ttf1Parser.parseClip(clipBytes);
      final rig =
          RigParser.parse(headerJson: rigData.json, binary: rigData.bin);
      final skin = SkinningEngine(clip: clip, rig: rig);

      final playback = PlaybackEngine()..show(skin);

      final helperCamera = OrbitCamera();
      ScenePoseHelper.applyClipFraming(helperCamera, clip);

      expect(helperCamera.distance, equals(playback.camera.distance));
      expect(helperCamera.target, equals(playback.camera.target));
    });

    test('applyClipFraming is a safe no-op when camera is null', () {
      final camera = OrbitCamera();
      final rigData = buildSyntheticRig();
      final clipBytes = buildSyntheticClip(rigHash: rigData.sha256Hex);
      final clip = Ttf1Parser.parseClip(clipBytes);
      final clipWithoutCamera = ExerciseClip(
        header: ClipHeader(
          rig: clip.header.rig,
          rigHash: clip.header.rigHash,
          fps: clip.header.fps,
          steps: clip.header.steps,
          paths: clip.header.paths,
          counts: clip.header.counts,
          colors: clip.header.colors,
          layout: clip.header.layout,
          guides: clip.header.guides,
          bounds: clip.header.bounds,
        ),
        payload: clipBytes,
      );

      // Should not throw
      ScenePoseHelper.applyClipFraming(camera, clipWithoutCamera);
    });

    test('computeMusclePaintWeights matches PaintSolver.paintMuscles', () {
      final rigData = buildSyntheticRig();
      final clipBytes = buildSyntheticClip(rigHash: rigData.sha256Hex);
      final clip = Ttf1Parser.parseClip(clipBytes);
      final rig =
          RigParser.parse(headerJson: rigData.json, binary: rigData.bin);
      final skin = SkinningEngine(clip: clip, rig: rig);

      final weightsDefault = ScenePoseHelper.computeMusclePaintWeights(skin);
      final muscleCount = (skin.clip.header.counts.length - 1).clamp(0, 64);
      final expectedDefaultOpacity = List<double>.filled(muscleCount, 1);
      final expectedDefaultWeights = PaintSolver.paintMuscles(
        skin,
        expectedDefaultOpacity,
      );

      expect(weightsDefault, equals(expectedDefaultWeights));

      const exercise = Exercise(
        id: 'test',
        name: 'Test',
        muscles: <ExerciseMuscle>[
          ExerciseMuscle(name: 'Chest', share: 1),
        ],
        mistakes: <ExerciseMistake>[],
        frames: 1,
        fps: 30,
      );

      final weightsCustom = ScenePoseHelper.computeMusclePaintWeights(
        skin,
        exercise: exercise,
        selectedMuscle: 1,
      );
      final expectedCustomOpacity = <double>[
        for (var i = 0; i < muscleCount; i++)
          if (i == 0) 1 else 1,
      ];
      final expectedCustomWeights = PaintSolver.paintMuscles(
        skin,
        expectedCustomOpacity,
        selected: 1,
      );

      expect(weightsCustom, equals(expectedCustomWeights));
    });
  });
}
