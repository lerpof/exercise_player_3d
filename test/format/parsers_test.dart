import 'dart:convert';
import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers.dart';

void main() {
  group('CatalogParser', () {
    test('parses valid catalog JSON array', () {
      const jsonStr = '''
      [
        {
          "id": "barbell-bench-press",
          "name": "Barbell Bench Press",
          "muscles": [{"name": "Chest", "share": 1.0}],
          "mistakes": [{"id": "flare", "region": "elbows", "label": "Elbows flare out"}],
          "frames": 108,
          "fps": 30,
          "set": "f_bench"
        }
      ]
      ''';

      final catalog = CatalogParser.parseJson(jsonStr);
      expect(catalog, hasLength(1));
      final ex = catalog.first;
      expect(ex.id, 'barbell-bench-press');
      expect(ex.name, 'Barbell Bench Press');
      expect(ex.frames, 108);
      expect(ex.fps, 30.0);
      expect(ex.set, 'f_bench');
      expect(ex.muscles.single, const ExerciseMuscle(name: 'Chest', share: 1));
      expect(
        ex.mistakes.single,
        const ExerciseMistake(
          id: 'flare',
          region: 'elbows',
          label: 'Elbows flare out',
        ),
      );
      expect(Exercise.fromJson(ex.toJson()), ex);
    });

    test('throws Ttf1FormatException on non-array JSON', () {
      expect(
        () => CatalogParser.parseJson('{}'),
        throwsA(isA<Ttf1FormatException>()),
      );
    });
  });

  group('Ttf1Parser', () {
    test('parses synthetic TTF1 clip header and typed payload sections', () {
      final rig = buildSyntheticRig();
      final bytes = buildSyntheticClip(
        rigHash: rig.sha256Hex,
        prop: 'bar-heavy',
        stationary: 'mat',
        pieces: [
          ['gym-bench', 0.0, 0.0, -0.1, 0.0, 0.0, 0.0, 1.0],
        ],
        rigid: ['cable-handle'],
      );

      final headerOnly = Ttf1Parser.parseHeader(bytes);
      expect(headerOnly.rig, 'body-grip-male');
      expect(headerOnly.rigHash, rig.sha256Hex);
      expect(headerOnly.fps, 30.0);
      expect(
        headerOnly.requiredEquipmentNames,
        {'bar-heavy', 'mat', 'gym-bench', 'cable-handle'},
      );
      expect(headerOnly.guides['flare']?.radius, closeTo(0.1, 1e-6));

      final clip = Ttf1Parser.parseClip(bytes);
      expect(clip.frameCount, 2);
      expect(clip.depth, orderedEquals([0.0, 1.0]));
      expect(clip.faces, orderedEquals([0]));
      expect(clip.regionVertices('elbows'), orderedEquals([1, 2]));
      final good = clip.float32Section('good');
      expect(good.length, 2 * 2 * 12);
      expect(good[0], 1.0);
      expect(good[24 + 7], closeTo(0.5, 1e-6));
    });

    test('parses parts (moving and fixed), water, timings, offsets', () {
      final depth = Float32List.fromList([0.0, 0.5]);
      final bytes = buildSyntheticTtf1(
        header: {
          'rig': 'body-palm-female',
          'rigHash': 'abc',
          'fps': 30,
          'steps': [
            [0, 1],
          ],
          'paths': {'good': 'good'},
          'timings': {'tempo': 'tempoTime'},
          'offsets': ['lean'],
          'overheadSwitch': 'press',
          'counts': [3],
          'colors': [0xFFFFFF],
          'water': 1.25,
          'parts': [
            [0, 0.02, 0.02, 0x333333],
            [1, 0.1, 0.2, 0x444444, 0, 0, 0, 1, 1, 1],
            [2, 0.05, 0.05, 0x555555],
          ],
          'layout': {
            'depth': [0, 8],
          },
        },
        payload: depth.buffer.asUint8List(),
      );

      final clip = Ttf1Parser.parseClip(bytes);
      expect(clip.header.water, 1.25);
      expect(clip.header.timings, {'tempo': 'tempoTime'});
      expect(clip.header.offsets, ['lean']);
      expect(clip.header.overheadSwitch, 'press');
      expect(clip.header.parts, hasLength(3));
      expect(clip.header.parts[0].shape, ClipPartShape.cylinder);
      expect(clip.header.parts[0].isMoving, isTrue);
      expect(clip.header.parts[1].shape, ClipPartShape.box);
      expect(clip.header.parts[1].isMoving, isFalse);
      expect(clip.header.parts[1].fixedEnd?.x, 1.0);
      expect(clip.header.parts[2].shape, ClipPartShape.ball);
    });

    test('rejects invalid magic bytes and bad payload offset', () {
      expect(
        () => Ttf1Parser.parseClip(
          Uint8List.fromList(utf8.encode('NOPE000012345678')),
        ),
        throwsA(isA<Ttf1FormatException>()),
      );

      final badOffset = Uint8List(32)..setRange(0, 4, Ttf1Parser.magicBytes);
      // Offset 18 is not a multiple of 16
      ByteData.sublistView(badOffset, 4, 8).setUint32(0, 18, Endian.little);
      expect(
        () => Ttf1Parser.parseClip(badOffset),
        throwsA(isA<Ttf1FormatException>()),
      );
    });
  });

  group('RigParser', () {
    test('parses valid rig and verifies SHA-256 rigHash', () {
      final synthetic = buildSyntheticRig();
      final rig = RigParser.parse(
        headerJson: synthetic.json,
        binary: synthetic.bin,
        expectedSha256: synthetic.sha256Hex,
      );
      expect(rig.drawnVertexCount, 3);
      expect(rig.skinVertexCount, 3);
      expect(rig.triangleCount, 1);
      expect(rig.jointCount, 2);
      expect(rig.sha256Hash, synthetic.sha256Hex);
    });

    test('throws RigHashMismatchException on wrong hash', () {
      final synthetic = buildSyntheticRig();
      expect(
        () => RigParser.parse(
          headerJson: synthetic.json,
          binary: synthetic.bin,
          expectedSha256:
              '0000000000000000000000000000000000000000000000000000000000000000',
        ),
        throwsA(isA<RigHashMismatchException>()),
      );
    });
  });

  group('EquipmentParser', () {
    test('parses valid equipment pair', () {
      final synthetic = buildSyntheticEquipment();
      final eq = EquipmentParser.parse(
        headerJson: synthetic.json,
        binary: synthetic.bin,
      );
      expect(eq.vertexCount, 3);
      expect(eq.triangleCount, 1);
      expect(eq.header.colors, [0xD4D4D4]);
      expect(eq.positions[0], closeTo(-0.5, 1e-6));
      expect(eq.normals[2], closeTo(1.0, 1e-6));
    });
  });
}
