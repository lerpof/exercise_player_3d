import 'dart:convert';
import 'dart:io';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../test_helpers.dart';

class _FakeAssetBundle extends CachingAssetBundle {
  _FakeAssetBundle(this.files);

  final Map<String, Uint8List> files;

  @override
  Future<ByteData> load(String key) async {
    final bytes = files[key];
    if (bytes == null) {
      throw StateError('Asset not found: $key');
    }
    return ByteData.sublistView(bytes);
  }
}

void main() {
  final syntheticRig = buildSyntheticRig();
  final syntheticEq = buildSyntheticEquipment();
  final syntheticClip = buildSyntheticClip(
    rigHash: syntheticRig.sha256Hex,
    prop: 'bar-heavy',
  );
  final fakeSkin = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);
  const catalogJson = '''
  [
    {
      "id": "barbell-bench-press",
      "name": "Barbell Bench Press",
      "muscles": [{"name": "Chest", "share": 1.0}],
      "mistakes": [],
      "frames": 2,
      "fps": 30
    }
  ]
  ''';

  group('MemoryExerciseDataSource', () {
    test('loadScene loads clip, verified rig, equipment, and skin', () async {
      final ds = MemoryExerciseDataSource(
        catalog: CatalogParser.parseJson(catalogJson),
        clips: {'barbell-bench-press-male': syntheticClip},
        rigs: {
          'body-grip-male': (json: syntheticRig.json, bin: syntheticRig.bin),
        },
        equipment: {'bar-heavy': syntheticEq},
        skins: {ExerciseSex.male: fakeSkin},
      );

      final catalog = await ds.loadCatalog();
      expect(catalog, hasLength(1));

      final scene = await ds.loadScene('barbell-bench-press', ExerciseSex.male);
      expect(scene.clip.frameCount, 2);
      expect(scene.rig.sha256Hash, syntheticRig.sha256Hex);
      expect(scene.equipment.keys, contains('bar-heavy'));
      expect(scene.skinBytes, fakeSkin);
    });
  });

  group('FileExerciseDataSource', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ex3d_file_test_');
      Future<void> write(List<String> parts, List<int> bytes) async {
        final file = File(p.joinAll([tempDir.path, ...parts]));
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes);
      }

      await write(['catalog.json'], utf8.encode(catalogJson));
      await write(['clips', 'barbell-bench-press-male.bin'], syntheticClip);
      await write(
        ['rigs', 'body-grip-male.json'],
        utf8.encode(syntheticRig.json),
      );
      await write(['rigs', 'body-grip-male.bin'], syntheticRig.bin);
      await write(
        ['equipment', 'bar-heavy.json'],
        utf8.encode(syntheticEq.json),
      );
      await write(['equipment', 'bar-heavy.bin'], syntheticEq.bin);
      await write(['skins', 'male.jpg'], fakeSkin);
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('loads full scene from directory structure', () async {
      final ds = FileExerciseDataSource(tempDir);
      final catalog = await ds.loadCatalog();
      expect(catalog.single.id, 'barbell-bench-press');

      final scene = await ds.loadScene('barbell-bench-press', ExerciseSex.male);
      expect(scene.clip.header.rig, 'body-grip-male');
      expect(scene.rig.triangleCount, 1);
      expect(scene.equipment['bar-heavy']?.triangleCount, 1);
      expect(scene.skinBytes, fakeSkin);
    });
  });

  group('AssetExerciseDataSource', () {
    test('loads full scene from Flutter AssetBundle', () async {
      final bundle = _FakeAssetBundle({
        'assets/ex/catalog.json': Uint8List.fromList(utf8.encode(catalogJson)),
        'assets/ex/clips/barbell-bench-press-male.bin': syntheticClip,
        'assets/ex/rigs/body-grip-male.json':
            Uint8List.fromList(utf8.encode(syntheticRig.json)),
        'assets/ex/rigs/body-grip-male.bin': syntheticRig.bin,
        'assets/ex/equipment/bar-heavy.json':
            Uint8List.fromList(utf8.encode(syntheticEq.json)),
        'assets/ex/equipment/bar-heavy.bin': syntheticEq.bin,
        'assets/ex/skins/male.jpg': fakeSkin,
      });

      final ds = AssetExerciseDataSource(prefix: 'assets/ex', bundle: bundle);
      final scene = await ds.loadScene('barbell-bench-press', ExerciseSex.male);
      expect(scene.clip.frameCount, 2);
      expect(scene.rig.jointCount, 2);
      expect(scene.equipment.keys, ['bar-heavy']);
      expect(scene.skinBytes, fakeSkin);
    });
  });

  group('RemoteExerciseDataSource', () {
    late Directory cacheDir;

    setUp(() async {
      cacheDir = await Directory.systemTemp.createTemp('ex3d_remote_test_');
    });

    tearDown(() async {
      if (cacheDir.existsSync()) {
        await cacheDir.delete(recursive: true);
      }
    });

    test(
        'lazily downloads clip then required assets and persists to disk cache',
        () async {
      final requestedPaths = <String>[];
      final files = <String, Uint8List>{
        '/data/catalog.json': Uint8List.fromList(utf8.encode(catalogJson)),
        '/data/clips/barbell-bench-press-male.bin': syntheticClip,
        '/data/rigs/body-grip-male.json':
            Uint8List.fromList(utf8.encode(syntheticRig.json)),
        '/data/rigs/body-grip-male.bin': syntheticRig.bin,
        '/data/equipment/bar-heavy.json':
            Uint8List.fromList(utf8.encode(syntheticEq.json)),
        '/data/equipment/bar-heavy.bin': syntheticEq.bin,
        '/data/skins/male.jpg': fakeSkin,
      };

      final client = MockClient((request) async {
        requestedPaths.add(request.url.path);
        final bytes = files[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final ds1 = RemoteExerciseDataSource.baseUrl(
        Uri.parse('https://cdn.example.com/data'),
        cacheDir: cacheDir,
        client: client,
      );

      final scene =
          await ds1.loadScene('barbell-bench-press', ExerciseSex.male);
      expect(scene.clip.frameCount, 2);
      expect(scene.rig.sha256Hash, syntheticRig.sha256Hex);
      expect(scene.equipment.keys, ['bar-heavy']);
      // Clip must be requested first before rig/equipment/skin
      expect(requestedPaths.first, '/data/clips/barbell-bench-press-male.bin');
      expect(requestedPaths, hasLength(6));

      // Second instance sharing the same disk cache makes zero HTTP calls.
      requestedPaths.clear();
      final ds2 = RemoteExerciseDataSource.baseUrl(
        Uri.parse('https://cdn.example.com/data'),
        cacheDir: cacheDir,
        client: client,
      );
      final cachedScene =
          await ds2.loadScene('barbell-bench-press', ExerciseSex.male);
      expect(cachedScene.clip.frameCount, 2);
      expect(requestedPaths, isEmpty);
    });

    test('evicts corrupt cached rig and re-fetches on hash mismatch', () async {
      // Pre-seed corrupt rig binary on disk
      final corruptRig =
          File(p.join(cacheDir.path, 'rigs', 'body-grip-male.bin'));
      await corruptRig.parent.create(recursive: true);
      await corruptRig.writeAsBytes([1, 2, 3, 4]);
      final rigJsonFile =
          File(p.join(cacheDir.path, 'rigs', 'body-grip-male.json'));
      await rigJsonFile.writeAsString(syntheticRig.json);

      var rigBinFetches = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('body-grip-male.bin')) {
          rigBinFetches++;
          return http.Response.bytes(syntheticRig.bin, 200);
        }
        if (request.url.path.endsWith('body-grip-male.json')) {
          return http.Response(syntheticRig.json, 200);
        }
        return http.Response('Not Found', 404);
      });

      final ds = RemoteExerciseDataSource.baseUrl(
        Uri.parse('https://cdn.example.com/data'),
        cacheDir: cacheDir,
        client: client,
      );

      final rig = await ds.loadRig(
        'body-grip-male',
        expectedSha256: syntheticRig.sha256Hex,
      );
      expect(rig.sha256Hash, syntheticRig.sha256Hex);
      expect(rigBinFetches, 1);
    });
  });
}
