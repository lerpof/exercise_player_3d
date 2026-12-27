import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
  final List<String> requestedKeys = [];

  @override
  Future<ByteData> load(String key) async {
    requestedKeys.add(key);
    final bytes = files[key];
    if (bytes == null) {
      throw StateError('Asset not found: $key');
    }
    return ByteData.sublistView(bytes);
  }
}

class _BareDataSource extends ExerciseDataSource {
  _BareDataSource({
    required this.catalog,
    required this.clips,
    required this.rigs,
    required this.skins,
  });

  final List<Exercise> catalog;
  final Map<String, Uint8List> clips;
  final Map<String, ({String json, Uint8List bin})> rigs;
  final Map<ExerciseSex, Uint8List> skins;
  final List<String> requestedClips = [];
  final List<String> requestedRigs = [];

  @override
  Future<List<Exercise>> loadCatalog() async => catalog;

  @override
  Future<ExerciseClip> loadClip(String exerciseId, ExerciseSex sex) async {
    final key = '$exerciseId-${sex.key}';
    requestedClips.add(key);
    final bytes = clips[key];
    if (bytes == null) {
      throw ExerciseDataException('Missing clip $key');
    }
    return Ttf1Parser.parseClip(bytes);
  }

  @override
  Future<ExerciseRig> loadRig(String rigName, {String? expectedSha256}) async {
    requestedRigs.add(rigName);
    final pair = rigs[rigName];
    if (pair == null) {
      throw ExerciseDataException('Missing rig $rigName');
    }
    return RigParser.parse(
      headerJson: pair.json,
      binary: pair.bin,
      expectedSha256: expectedSha256,
    );
  }

  @override
  Future<ExerciseEquipment> loadEquipment(String name) =>
      throw const ExerciseDataException('Unused');

  @override
  Future<Uint8List> loadSkin(ExerciseSex sex) async {
    final bytes = skins[sex];
    if (bytes == null) {
      throw ExerciseDataException('Missing skin ${sex.key}');
    }
    return bytes;
  }
}

Uint8List _buildClipBytes({
  required String rigHash,
  String rig = 'body-grip-male',
  List<int> counts = const [0, 3],
  List<int> faces = const [0],
  bool includeFacesSection = true,
}) {
  const jointCount = 2;
  final depth = Float32List.fromList([0.0, 1.0]);
  final good = Float32List(2 * jointCount * 12);
  for (var pose = 0; pose < 2; pose++) {
    for (var j = 0; j < jointCount; j++) {
      final base = (pose * jointCount + j) * 12;
      good[base + 0] = 1;
      good[base + 5] = 1;
      good[base + 10] = 1;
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
  if (includeFacesSection) {
    addSection('faces', Uint16List.fromList(faces), align: 2);
  }

  final header = <String, Object?>{
    'rig': rig,
    'rigHash': rigHash,
    'fps': 30,
    'steps': [
      [0],
    ],
    'paths': {'good': 'good'},
    'counts': counts,
    'colors': [
      0xBDC6C7,
      for (var i = 1; i < counts.length; i++) 0xFF5A4E,
    ],
    'layout': layout,
  };

  return buildSyntheticTtf1(header: header, payload: builder.toBytes());
}

Exercise _exercise(String id, List<String> muscles) => Exercise(
      id: id,
      name: id,
      muscles: [
        for (var i = 0; i < muscles.length; i++)
          ExerciseMuscle(name: muscles[i], share: i == 0 ? 1.0 : 0.5),
      ],
      mistakes: const [],
      frames: 2,
      fps: 30,
    );

void main() {
  final syntheticRig = buildSyntheticRig();
  final fakeSkin = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);
  final encodedMaleAnatomy = AnatomyParser.encode(
    BodyAnatomy(
      rig: 'body-palm-flat-male',
      muscles: const ['Chest', 'Triceps'],
      counts: const [2, 1],
      faces: Uint16List.fromList([1, 3, 5]),
    ),
  );

  // Set-cover fixture:
  // - bench-press covers {Chest, Triceps}
  // - fly covers {Chest} (subsumed by bench-press, must NOT be fetched)
  // - overhead-press covers {Shoulders, Triceps}
  // - curl covers {Biceps}
  // Minimal cover: bench-press, overhead-press, curl.
  final coverCatalog = [
    _exercise('bench-press', ['Chest', 'Triceps']),
    _exercise('fly', ['Chest']),
    _exercise('overhead-press', ['Shoulders', 'Triceps']),
    _exercise('curl', ['Biceps']),
  ];
  final coverClipsMale = <String, Uint8List>{
    'bench-press-male': _buildClipBytes(
      rigHash: syntheticRig.sha256Hex,
      counts: [10, 6, 3],
      faces: [1, 2, 10],
    ),
    'fly-male': _buildClipBytes(
      rigHash: syntheticRig.sha256Hex,
      counts: [10, 3],
      faces: [99],
    ),
    'overhead-press-male': _buildClipBytes(
      rigHash: syntheticRig.sha256Hex,
      counts: [10, 3, 3],
      faces: [20, 11],
    ),
    'curl-male': _buildClipBytes(
      rigHash: syntheticRig.sha256Hex,
      counts: [10, 3],
      faces: [30],
    ),
  };

  group('MemoryExerciseDataSource.loadAnatomy', () {
    test('loads directly from provided anatomy buffer and caches', () async {
      final ds = MemoryExerciseDataSource(
        anatomy: {
          ExerciseSex.male: (
            json: encodedMaleAnatomy.headerJson,
            bin: encodedMaleAnatomy.binary,
          ),
        },
      );

      final first = await ds.loadAnatomy(ExerciseSex.male);
      final second = await ds.loadAnatomy(ExerciseSex.male);

      expect(identical(first, second), isTrue);
      expect(first.rig, 'body-palm-flat-male');
      expect(first.muscles, orderedEquals(['Chest', 'Triceps']));
      expect(first.facesForMuscle('Chest'), orderedEquals([1, 3]));
      expect(first.facesForMuscle('Triceps'), orderedEquals([5]));
    });

    test('falls back to greedy set-cover clip derivation when anatomy absent',
        () async {
      final ds = MemoryExerciseDataSource(
        catalog: coverCatalog,
        clips: coverClipsMale,
      );

      final anatomy = await ds.loadAnatomy(ExerciseSex.male);
      expect(anatomy.rig, 'body-palm-flat-male');
      expect(
        anatomy.muscles,
        orderedEquals(['Biceps', 'Chest', 'Shoulders', 'Triceps']),
      );
      expect(anatomy.facesForMuscle('Chest'), orderedEquals([1, 2]));
      expect(anatomy.facesForMuscle('Triceps'), orderedEquals([10, 11]));
      expect(anatomy.facesForMuscle('Shoulders'), orderedEquals([20]));
      expect(anatomy.facesForMuscle('Biceps'), orderedEquals([30]));
    });

    test('returns empty anatomy when catalog is empty or clips lack faces',
        () async {
      final emptyDs = MemoryExerciseDataSource();
      final emptyAnatomy = await emptyDs.loadAnatomy(ExerciseSex.female);
      expect(emptyAnatomy.rig, 'body-palm-flat-female');
      expect(emptyAnatomy.muscles, isEmpty);
      expect(emptyAnatomy.counts, isEmpty);
      expect(emptyAnatomy.faces, isEmpty);

      final noFacesDs = MemoryExerciseDataSource(
        catalog: [
          _exercise('plank', ['Abs']),
        ],
        clips: {
          'plank-female': _buildClipBytes(
            rigHash: syntheticRig.sha256Hex,
            counts: const [3],
            faces: const [],
            includeFacesSection: false,
          ),
        },
      );
      final noFacesAnatomy = await noFacesDs.loadAnatomy(ExerciseSex.female);
      expect(noFacesAnatomy.rig, 'body-palm-flat-female');
      expect(noFacesAnatomy.muscles, isEmpty);
      expect(noFacesAnatomy.faces, isEmpty);
    });
  });

  group('FileExerciseDataSource.loadAnatomy', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ex3d_anatomy_file_');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> writeFile(List<String> parts, List<int> bytes) async {
      final file = File(p.joinAll([tempDir.path, ...parts]));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    }

    test('loads anatomy/<sex>.{json,bin} directly and caches in memory',
        () async {
      await writeFile(
        ['anatomy', 'male.json'],
        utf8.encode(encodedMaleAnatomy.headerJson),
      );
      await writeFile(['anatomy', 'male.bin'], encodedMaleAnatomy.binary);

      final ds = FileExerciseDataSource(tempDir);
      final anatomy = await ds.loadAnatomy(ExerciseSex.male);
      expect(anatomy.muscles, orderedEquals(['Chest', 'Triceps']));
      expect(anatomy.facesForMuscle('Chest'), orderedEquals([1, 3]));

      // Remove files to prove in-memory cache serves subsequent calls.
      await Directory(p.join(tempDir.path, 'anatomy')).delete(recursive: true);
      final cached = await ds.loadAnatomy(ExerciseSex.male);
      expect(identical(anatomy, cached), isTrue);
    });

    test('falls back to clip derivation when anatomy bin is missing', () async {
      await writeFile(
        ['anatomy', 'male.json'],
        utf8.encode(encodedMaleAnatomy.headerJson),
      );
      await writeFile(
        ['catalog.json'],
        utf8.encode(jsonEncode(coverCatalog.map((e) => e.toJson()).toList())),
      );
      for (final entry in coverClipsMale.entries) {
        await writeFile(['clips', '${entry.key}.bin'], entry.value);
      }

      final ds = FileExerciseDataSource(tempDir);
      final anatomy = await ds.loadAnatomy(ExerciseSex.male);
      expect(
        anatomy.muscles,
        orderedEquals(['Biceps', 'Chest', 'Shoulders', 'Triceps']),
      );
    });
  });

  group('AssetExerciseDataSource.loadAnatomy', () {
    test('loads anatomy asset directly and caches in memory', () async {
      final bundle = _FakeAssetBundle({
        'assets/ex/anatomy/male.json':
            Uint8List.fromList(utf8.encode(encodedMaleAnatomy.headerJson)),
        'assets/ex/anatomy/male.bin': encodedMaleAnatomy.binary,
      });

      final ds = AssetExerciseDataSource(prefix: 'assets/ex', bundle: bundle);
      final first = await ds.loadAnatomy(ExerciseSex.male);
      final second = await ds.loadAnatomy(ExerciseSex.male);

      expect(identical(first, second), isTrue);
      expect(first.muscles, orderedEquals(['Chest', 'Triceps']));
      expect(
        bundle.requestedKeys,
        orderedEquals([
          'assets/ex/anatomy/male.json',
          'assets/ex/anatomy/male.bin',
        ]),
      );
    });

    test('falls back to minimal set-cover clips when anatomy asset missing',
        () async {
      final bundle = _FakeAssetBundle({
        'assets/ex/catalog.json': Uint8List.fromList(
          utf8.encode(jsonEncode(coverCatalog.map((e) => e.toJson()).toList())),
        ),
        for (final entry in coverClipsMale.entries)
          'assets/ex/clips/${entry.key}.bin': entry.value,
      });

      final ds = AssetExerciseDataSource(prefix: 'assets/ex', bundle: bundle);
      final anatomy = await ds.loadAnatomy(ExerciseSex.male);

      expect(
        anatomy.muscles,
        orderedEquals(['Biceps', 'Chest', 'Shoulders', 'Triceps']),
      );
      expect(
        bundle.requestedKeys,
        isNot(contains('assets/ex/clips/fly-male.bin')),
      );
    });
  });

  group('RemoteExerciseDataSource.loadAnatomy', () {
    late Directory cacheDir;

    setUp(() async {
      cacheDir = await Directory.systemTemp.createTemp('ex3d_anatomy_remote_');
    });

    tearDown(() async {
      if (cacheDir.existsSync()) {
        await cacheDir.delete(recursive: true);
      }
    });

    test('fetches anatomy.<sex>.{json,bin}, caches in memory and on disk',
        () async {
      final requestedPaths = <String>[];
      final files = <String, Uint8List>{
        '/data/anatomy/male.json':
            Uint8List.fromList(utf8.encode(encodedMaleAnatomy.headerJson)),
        '/data/anatomy/male.bin': encodedMaleAnatomy.binary,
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

      final first = await ds1.loadAnatomy(ExerciseSex.male);
      final second = await ds1.loadAnatomy(ExerciseSex.male);
      expect(identical(first, second), isTrue);
      expect(first.muscles, orderedEquals(['Chest', 'Triceps']));
      expect(
        requestedPaths,
        unorderedEquals(['/data/anatomy/male.json', '/data/anatomy/male.bin']),
      );

      // Fresh instance sharing disk cache makes zero HTTP calls.
      requestedPaths.clear();
      final ds2 = RemoteExerciseDataSource.baseUrl(
        Uri.parse('https://cdn.example.com/data'),
        cacheDir: cacheDir,
        client: client,
      );
      final diskCached = await ds2.loadAnatomy(ExerciseSex.male);
      expect(diskCached.muscles, orderedEquals(['Chest', 'Triceps']));
      expect(requestedPaths, isEmpty);
    });

    test('falls back to greedy set-cover clips on 404 anatomy', () async {
      final requestedPaths = <String>[];
      final files = <String, Uint8List>{
        '/data/catalog.json': Uint8List.fromList(
          utf8.encode(jsonEncode(coverCatalog.map((e) => e.toJson()).toList())),
        ),
        for (final entry in coverClipsMale.entries)
          '/data/clips/${entry.key}.bin': entry.value,
      };

      final client = MockClient((request) async {
        requestedPaths.add(request.url.path);
        final bytes = files[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final ds = RemoteExerciseDataSource.baseUrl(
        Uri.parse('https://cdn.example.com/data'),
        cacheDir: cacheDir,
        client: client,
      );

      final anatomy = await ds.loadAnatomy(ExerciseSex.male);
      expect(
        anatomy.muscles,
        orderedEquals(['Biceps', 'Chest', 'Shoulders', 'Triceps']),
      );
      expect(requestedPaths, isNot(contains('/data/clips/fly-male.bin')));
    });
  });

  group('ExerciseDataSource.loadMuscleMapScene & subclass compatibility', () {
    test(
        'custom ExerciseDataSource without loadAnatomy override compiles and uses greedy set-cover',
        () async {
      final ds = _BareDataSource(
        catalog: coverCatalog,
        clips: coverClipsMale,
        rigs: {
          'body-palm-flat-male': (
            json: syntheticRig.json,
            bin: syntheticRig.bin,
          ),
        },
        skins: {ExerciseSex.male: fakeSkin},
      );

      final scene = await ds.loadMuscleMapScene(ExerciseSex.male);
      expect(scene.rigName, 'body-palm-flat-male');
      expect(scene.rig.jointCount, 2);
      expect(scene.rig.triangleCount, 1);
      expect(scene.skinBytes, fakeSkin);
      expect(
        scene.anatomy.muscles,
        orderedEquals(['Biceps', 'Chest', 'Shoulders', 'Triceps']),
      );
      expect(
        ds.requestedClips,
        unorderedEquals([
          'bench-press-male',
          'overhead-press-male',
          'curl-male',
        ]),
      );
      expect(ds.requestedClips, isNot(contains('fly-male')));
    });

    test(
        'falls back from body-palm-flat-<sex> to body-grip-<sex> when palm-flat rig is missing',
        () async {
      final ds = _BareDataSource(
        catalog: coverCatalog,
        clips: coverClipsMale,
        rigs: {
          'body-grip-male': (json: syntheticRig.json, bin: syntheticRig.bin),
        },
        skins: {ExerciseSex.male: fakeSkin},
      );

      final scene = await ds.loadMuscleMapScene(ExerciseSex.male);
      expect(scene.rigName, 'body-grip-male');
      expect(scene.rig.jointCount, 2);
      expect(scene.rig.triangleCount, 1);
      expect(
        ds.requestedRigs,
        orderedEquals(['body-palm-flat-male', 'body-grip-male']),
      );
    });

    test('respects explicit rigName override without falling back to grip rig',
        () async {
      final ds = _BareDataSource(
        catalog: coverCatalog,
        clips: coverClipsMale,
        rigs: {
          'body-grip-male': (json: syntheticRig.json, bin: syntheticRig.bin),
          'custom-rig-male': (json: syntheticRig.json, bin: syntheticRig.bin),
        },
        skins: {ExerciseSex.male: fakeSkin},
      );

      final customScene = await ds.loadMuscleMapScene(
        ExerciseSex.male,
        rigName: 'custom-rig-male',
      );
      expect(customScene.rigName, 'custom-rig-male');

      await expectLater(
        () => ds.loadMuscleMapScene(
          ExerciseSex.male,
          rigName: 'body-palm-flat-male',
        ),
        throwsA(isA<ExerciseDataException>()),
      );
    });

    test(
        'rejects malicious rigName and anatomy.rig on FileExerciseDataSource and RemoteExerciseDataSource',
        () async {
      final rootDir =
          await Directory.systemTemp.createTemp('ex3d_anatomy_trav_file_');
      final cacheDir =
          await Directory.systemTemp.createTemp('ex3d_anatomy_trav_remote_');
      addTearDown(() async {
        if (rootDir.existsSync()) await rootDir.delete(recursive: true);
        if (cacheDir.existsSync()) await cacheDir.delete(recursive: true);
      });

      final anatomyDir = Directory(p.join(rootDir.path, 'anatomy'))
        ..createSync(recursive: true);
      await File(p.join(anatomyDir.path, 'male.json'))
          .writeAsString(encodedMaleAnatomy.headerJson);
      await File(p.join(anatomyDir.path, 'male.bin'))
          .writeAsBytes(encodedMaleAnatomy.binary);

      final fileDs = FileExerciseDataSource(rootDir);
      final remoteDs = RemoteExerciseDataSource.baseUrl(
        Uri.parse('https://cdn.example.com/data'),
        cacheDir: cacheDir,
        client: MockClient((request) async {
          if (request.url.path == '/data/anatomy/male.json') {
            return http.Response(encodedMaleAnatomy.headerJson, 200);
          }
          if (request.url.path == '/data/anatomy/male.bin') {
            return http.Response.bytes(encodedMaleAnatomy.binary, 200);
          }
          return http.Response('Not Found', 404);
        }),
      );

      for (final badRig in ['../evil', 'a/b', r'a\b', '../../escape']) {
        await expectLater(
          () => fileDs.loadMuscleMapScene(ExerciseSex.male, rigName: badRig),
          throwsA(isA<ExerciseDataException>()),
          reason: 'FileExerciseDataSource.loadMuscleMapScene("$badRig")',
        );
        await expectLater(
          () => fileDs.loadRig(badRig),
          throwsA(isA<ExerciseDataException>()),
          reason: 'FileExerciseDataSource.loadRig("$badRig")',
        );
        await expectLater(
          () => remoteDs.loadMuscleMapScene(ExerciseSex.male, rigName: badRig),
          throwsA(isA<ExerciseDataException>()),
          reason: 'RemoteExerciseDataSource.loadMuscleMapScene("$badRig")',
        );
        await expectLater(
          () => remoteDs.loadRig(badRig),
          throwsA(isA<ExerciseDataException>()),
          reason: 'RemoteExerciseDataSource.loadRig("$badRig")',
        );
      }

      // Also reject a malicious anatomy.rig returned by a custom loadAnatomy().
      final maliciousAnatomyDs = _MaliciousAnatomyDataSource(
        catalog: coverCatalog,
        clips: coverClipsMale,
        rigs: const {},
        skins: {ExerciseSex.male: fakeSkin},
        badRig: '../evil',
      );
      await expectLater(
        () => maliciousAnatomyDs.loadMuscleMapScene(ExerciseSex.male),
        throwsA(isA<ExerciseDataException>()),
      );
    });
  });
}

class _MaliciousAnatomyDataSource extends _BareDataSource {
  _MaliciousAnatomyDataSource({
    required super.catalog,
    required super.clips,
    required super.rigs,
    required super.skins,
    required this.badRig,
  });

  final String badRig;

  @override
  Future<BodyAnatomy> loadAnatomy(ExerciseSex sex) async => BodyAnatomy(
        rig: badRig,
        muscles: const [],
        counts: const [],
        faces: Uint16List(0),
      );
}
