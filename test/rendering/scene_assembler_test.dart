import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/scene_assembler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers.dart';

void main() {
  ExerciseSceneAssets buildScene({
    required Map<String, Object?> headerOverrides,
    required Map<String, TypedData> extraSections,
    required Map<String, ExerciseEquipment> equipment,
  }) {
    final synRig = buildSyntheticRig();
    final rig = RigParser.parse(headerJson: synRig.json, binary: synRig.bin);

    final depth = Float32List.fromList([0.0, 1.0]);
    final good = Float32List(2 * 2 * 12);
    for (var pose = 0; pose < 2; pose++) {
      for (var j = 0; j < 2; j++) {
        final base = (pose * 2 + j) * 12;
        good[base + 0] = 1;
        good[base + 5] = 1;
        good[base + 10] = 1;
        good[base + 3] = pose * 0.25; // tx
        good[base + 7] = pose * 0.5; // ty
        good[base + 11] = pose * -0.1; // tz
      }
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

    addSection('depth', depth);
    addSection('good', good);
    for (final entry in extraSections.entries) {
      addSection(entry.key, entry.value);
    }

    final clipBytes = buildSyntheticTtf1(
      header: <String, Object?>{
        'rig': 'body-grip-male',
        'rigHash': synRig.sha256Hex,
        'fps': 30,
        'steps': [
          [0],
        ],
        'paths': {'good': 'good'},
        'counts': [3],
        'colors': [0xBDC6C7],
        'layout': layout,
        ...headerOverrides,
      },
      payload: builder.toBytes(),
    );

    return ExerciseSceneAssets(
      clip: Ttf1Parser.parseClip(clipBytes),
      rig: rig,
      equipment: equipment,
      skinBytes: Uint8List(0),
    );
  }

  ExerciseEquipment parseSyntheticEq() {
    final eq = buildSyntheticEquipment();
    return EquipmentParser.parse(headerJson: eq.json, binary: eq.bin);
  }

  group('SceneAssembler', () {
    test(
        'assembles and updates stationary, pieces, bar prop, rigid, and fixed/moving parts',
        () {
      final benchMesh = parseSyntheticEq();
      final plateMesh = parseSyntheticEq();
      final barMesh = parseSyntheticEq();
      final leverMesh = parseSyntheticEq();

      // 2 poses: bar moves from (0,1,0) -> (0.5,2,0)
      final goodBar = Float32List.fromList([
        0,
        1,
        0,
        0.5,
        2,
        0,
      ]);
      // 2 poses * 2 rigid (one missing mesh to test index alignment) * 7 floats
      final goodRigid = Float32List.fromList([
        // pose 0: missing rigid + lever rigid
        0, 0, 0, 0, 0, 0, 1,
        1, 2, 3, 0, 0, 0, 1,
        // pose 1: missing rigid + lever rigid
        0, 0, 0, 0, 0, 0, 1,
        4, 5, 6, 0, 0, 0.7071068, 0.7071068,
      ]);
      // 2 poses * 1 moving part * 6 floats: collapsed at pose 0, 3m tall at pose 1
      final goodParts = Float32List.fromList([
        0,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        1,
        3,
        0,
      ]);

      final assets = buildScene(
        headerOverrides: {
          'stationary': 'bench',
          'pieces': [
            ['plate', 1.0, 0.5, -0.5, 0.0, 0.0, 0.0, 2.0],
            ['missing-piece', 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],
          ],
          'prop': 'bar',
          'rigid': ['missing-rigid', 'lever'],
          'parts': [
            // Fixed cylinder from (0,0,0) to (0,2,0)
            [0, 0.04, 0.04, 0xFF0000, 0.0, 0.0, 0.0, 0.0, 2.0, 0.0],
            // Moving box
            [1, 0.1, 0.2, 0x00FF00],
          ],
        },
        extraSections: {
          'goodBar': goodBar,
          'goodRigid': goodRigid,
          'goodParts': goodParts,
        },
        equipment: {
          'bench': benchMesh,
          'plate': plateMesh,
          'bar': barMesh,
          'lever': leverMesh,
        },
      );

      final skin = SkinningEngine(clip: assets.clip, rig: assets.rig);
      final assembler = SceneAssembler(assets: assets, skin: skin);

      // Expected instances: stationary(1) + valid piece(1) + bar prop(1) + valid rigid(1) + fixed part(1) + moving part(1) = 6
      expect(assembler.instances, hasLength(6));
      expect(() => assembler.instances.clear(), throwsUnsupportedError);

      // 1. Stationary at origin
      expect(assembler.instances[0].mesh, same(benchMesh));
      expect(assembler.instances[0].transform.position.length, 0);

      // 2. Positioned piece with normalized quaternion
      expect(assembler.instances[1].mesh, same(plateMesh));
      expect(assembler.instances[1].transform.position.x, closeTo(1.0, 1e-6));
      expect(assembler.instances[1].transform.position.y, closeTo(0.5, 1e-6));
      expect(assembler.instances[1].transform.position.z, closeTo(-0.5, 1e-6));
      expect(assembler.instances[1].transform.rotation.w, closeTo(1.0, 1e-6));

      // 5 (index 4). Fixed procedural part initialized immediately
      expect(assembler.instances[4].transform.visible, isTrue);
      expect(assembler.instances[4].transform.position.y, closeTo(1.0, 1e-6));
      expect(assembler.instances[4].transform.scale.x, closeTo(0.04, 1e-6));
      expect(assembler.instances[4].transform.scale.y, closeTo(2.0, 1e-6));
      expect(assembler.instances[4].transform.scale.z, closeTo(0.04, 1e-6));

      // Pose frame 0 -> updateTransforms
      skin.pose(0);
      assembler.updateTransforms(skin);

      // 3 (index 2). Bar prop
      expect(assembler.instances[2].mesh, same(barMesh));
      expect(assembler.instances[2].transform.position.x, closeTo(0.0, 1e-6));
      expect(assembler.instances[2].transform.position.y, closeTo(1.0, 1e-6));

      // 4 (index 3). Rigid lever (index 1 in goodRigid after missing-rigid)
      expect(assembler.instances[3].mesh, same(leverMesh));
      expect(assembler.instances[3].transform.position.x, closeTo(1.0, 1e-6));
      expect(assembler.instances[3].transform.position.y, closeTo(2.0, 1e-6));
      expect(assembler.instances[3].transform.position.z, closeTo(3.0, 1e-6));

      // 5 (index 5). Moving part collapsed at pose 0 -> visible = false
      expect(assembler.instances[5].transform.visible, isFalse);

      // Pose frame 1 -> updateTransforms
      skin.pose(1);
      assembler.updateTransforms(skin);

      // Bar moved
      expect(assembler.instances[2].transform.position.x, closeTo(0.5, 1e-6));
      expect(assembler.instances[2].transform.position.y, closeTo(2.0, 1e-6));

      // Rigid moved & rotated 90 deg around Z
      final rigidTr = assembler.instances[3].transform;
      expect(rigidTr.position.x, closeTo(4.0, 1e-6));
      expect(rigidTr.position.y, closeTo(5.0, 1e-6));
      expect(rigidTr.position.z, closeTo(6.0, 1e-6));
      expect(rigidTr.rotation.z, closeTo(0.7071068, 1e-5));

      // Moving part stretched to length 3 at x=1, y=1.5
      expect(assembler.instances[5].transform.visible, isTrue);
      expect(assembler.instances[5].transform.position.x, closeTo(1.0, 1e-6));
      expect(assembler.instances[5].transform.position.y, closeTo(1.5, 1e-6));
      expect(assembler.instances[5].transform.scale.x, closeTo(0.1, 1e-6));
      expect(assembler.instances[5].transform.scale.y, closeTo(3.0, 1e-6));
      expect(assembler.instances[5].transform.scale.z, closeTo(0.2, 1e-6));

      // Fixed part remains untouched
      expect(assembler.instances[4].transform.position.y, closeTo(1.0, 1e-6));
      expect(assembler.instances[4].transform.scale.y, closeTo(2.0, 1e-6));
    });

    test('assembles and updates prop held by multiple propJoints', () {
      final dumbbellMesh = parseSyntheticEq();

      final assets = buildScene(
        headerOverrides: {
          'prop': 'dumbbell',
          'propJoints': ['pelvis', 'upperL'],
        },
        extraSections: const {},
        equipment: {'dumbbell': dumbbellMesh},
      );

      final skin = SkinningEngine(clip: assets.clip, rig: assets.rig);
      final assembler = SceneAssembler(assets: assets, skin: skin);

      expect(assembler.instances, hasLength(2));
      expect(assembler.instances[0].mesh, same(dumbbellMesh));
      expect(assembler.instances[1].mesh, same(dumbbellMesh));

      skin.pose(1);
      assembler.updateTransforms(skin);

      for (final inst in assembler.instances) {
        expect(inst.transform.position.x, closeTo(0.25, 1e-6));
        expect(inst.transform.position.y, closeTo(0.5, 1e-6));
        expect(inst.transform.position.z, closeTo(-0.1, 1e-6));
        expect(inst.transform.rotation.w, closeTo(1.0, 1e-6));
      }
    });
  });
}
