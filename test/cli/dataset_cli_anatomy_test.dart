import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:exercise_player_3d/src/cli/dataset_cli.dart';
import 'package:exercise_player_3d/src/format/anatomy_parser.dart';
import 'package:exercise_player_3d/src/models/body_anatomy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../test_helpers.dart';

Uint8List _buildAnatomyClip({
  required String rigHash,
  required List<int> counts,
  required List<int> faces,
  String rig = 'body-male',
  bool includeFacesSection = true,
}) {
  final depth = Float32List.fromList([0.0, 1.0]);
  final good = Float32List(2 * 2 * 12);
  for (var pose = 0; pose < 2; pose++) {
    for (var j = 0; j < 2; j++) {
      final base = (pose * 2 + j) * 12;
      good[base + 0] = 1;
      good[base + 5] = 1;
      good[base + 10] = 1;
    }
  }
  final facesList = Uint16List.fromList(faces);

  final builder = BytesBuilder();
  final layout = <String, List<int>>{};

  void addSection(String name, TypedData data, {int align = 4}) {
    final rem = builder.length % align;
    if (rem != 0) {
      builder.add(Uint8List(align - rem));
    }
    final offset = builder.length;
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    builder.add(bytes);
    layout[name] = [offset, bytes.length];
  }

  addSection('depth', depth);
  addSection('good', good);
  if (includeFacesSection) {
    addSection('faces', facesList, align: 2);
  }

  return buildSyntheticTtf1(
    header: <String, Object?>{
      'rig': rig,
      'rigHash': rigHash,
      'fps': 30,
      'steps': [
        [0],
      ],
      'paths': {'good': 'good'},
      'counts': counts,
      'colors': List<int>.filled(counts.length, 0xBDC6C7),
      'layout': layout,
    },
    payload: builder.toBytes(),
  );
}

void main() {
  group('BuildAnatomyOptions.parse & CLI help', () {
    test('parses required and optional flags with defaults', () {
      final opts = BuildAnatomyOptions.parse(['--dir', '/tmp/ds']);
      expect(opts.dir, '/tmp/ds');
      expect(opts.sex, DatasetSex.both);
      expect(opts.rigPrefix, BuildAnatomyOptions.defaultRigPrefix);
      expect(opts.force, isFalse);
      expect(opts.showHelp, isFalse);
    });

    test('parses explicit --sex, --rig-prefix, --force, and inline values', () {
      final opts = BuildAnatomyOptions.parse([
        '--dir=/tmp/ds',
        '--sex=female',
        '--rig-prefix=custom-rig',
        '--force',
      ]);
      expect(opts.dir, '/tmp/ds');
      expect(opts.sex, DatasetSex.female);
      expect(opts.rigPrefix, 'custom-rig');
      expect(opts.force, isTrue);
    });

    test('returns showHelp for --help and -h', () {
      expect(BuildAnatomyOptions.parse(['--help']).showHelp, isTrue);
      expect(BuildAnatomyOptions.parse(['-h']).showHelp, isTrue);
    });

    test('rejects missing, empty, or invalid options', () {
      for (final badArgs in <List<String>>[
        [],
        ['--dir', '   '],
        ['--dir', '/tmp/ds', '--sex', 'other'],
        ['--dir', '/tmp/ds', '--rig-prefix', ''],
        ['--dir', '/tmp/ds', '--rig-prefix', '../evil'],
        ['--dir', '/tmp/ds', '--force=true'],
        ['--dir', '/tmp/ds', '--bogus'],
        ['--dir', '/tmp/ds', 'positional'],
      ]) {
        expect(
          () => BuildAnatomyOptions.parse(badArgs),
          throwsFormatException,
          reason: 'Expected FormatException for $badArgs',
        );
      }
    });

    test('top-level, build-anatomy, and fetch --help include anatomy docs',
        () async {
      final topOut = StringBuffer();
      expect(
        await runDatasetCli(['--help'], out: topOut, err: StringBuffer()),
        0,
      );
      expect(topOut.toString(), contains('build-anatomy'));

      final buildOut = StringBuffer();
      expect(
        await runDatasetCli(
          ['build-anatomy', '--help'],
          out: buildOut,
          err: StringBuffer(),
        ),
        0,
      );
      expect(buildOut.toString(), contains('--dir'));
      expect(buildOut.toString(), contains('--rig-prefix'));
      expect(buildOut.toString(), contains('--force'));

      final fetchOut = StringBuffer();
      expect(
        await runDatasetCli(
          ['fetch', '--help'],
          out: fetchOut,
          err: StringBuffer(),
        ),
        0,
      );
      expect(fetchOut.toString(), contains('--anatomy'));
    });

    test('returns exit code 64 on invalid build-anatomy flags', () async {
      final err = StringBuffer();
      final code = await runDatasetCli(
        ['build-anatomy', '--bogus'],
        out: StringBuffer(),
        err: err,
      );
      expect(code, 64);
      expect(err.toString(), isNotEmpty);
    });
  });

  group('Dataset CLI build-anatomy', () {
    late Directory dataDir;
    late String rigHash;

    setUp(() async {
      dataDir = await Directory.systemTemp.createTemp('ex3d_cli_anatomy_');
      rigHash = buildSyntheticRig().sha256Hex;

      await File(p.join(dataDir.path, 'catalog.json')).writeAsString(
        jsonEncode([
          {
            'id': 'bench-press',
            'name': 'Bench Press',
            'muscles': [
              {'name': 'Chest', 'share': 1.0},
              {'name': 'Triceps', 'share': 0.5},
            ],
            'mistakes': <Object>[],
            'frames': 2,
            'fps': 30,
          },
          {
            'id': 'curl',
            'name': 'Curl',
            'muscles': [
              {'name': 'Biceps', 'share': 1.0},
              {'name': 'Chest', 'share': 0.2},
            ],
            'mistakes': <Object>[],
            'frames': 2,
            'fps': 30,
          },
        ]),
      );

      final clipsDir = Directory(p.join(dataDir.path, 'clips'))
        ..createSync(recursive: true);

      // Male clips: Chest overlaps boundary tri 10 with Triceps, and unions 5 + 2.
      await File(p.join(clipsDir.path, 'bench-press-male.bin')).writeAsBytes(
        _buildAnatomyClip(
          rigHash: rigHash,
          rig: 'body-grip-male',
          counts: [120, 6, 6],
          faces: [10, 5, 10, 30],
        ),
      );
      await File(p.join(clipsDir.path, 'curl-male.bin')).writeAsBytes(
        _buildAnatomyClip(
          rigHash: rigHash,
          counts: [90, 6, 3],
          faces: [40, 20, 2],
        ),
      );

      // Female clips: distinct triangle indices.
      await File(p.join(clipsDir.path, 'bench-press-female.bin')).writeAsBytes(
        _buildAnatomyClip(
          rigHash: rigHash,
          rig: 'body-grip-female',
          counts: [100, 3, 3],
          faces: [7, 14],
        ),
      );
      await File(p.join(clipsDir.path, 'curl-female.bin')).writeAsBytes(
        _buildAnatomyClip(
          rigHash: rigHash,
          rig: 'body-female',
          counts: [80, 3, 3],
          faces: [21, 7],
        ),
      );
    });

    tearDown(() async {
      if (dataDir.existsSync()) {
        await dataDir.delete(recursive: true);
      }
    });

    test('derives valid anatomy/male.{json,bin} and anatomy/female.{json,bin}',
        () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runDatasetCli(
        ['build-anatomy', '--dir', dataDir.path],
        out: out,
        err: err,
      );

      expect(code, 0, reason: err.toString());
      expect(err.toString(), isEmpty);
      expect(out.toString(), contains('anatomy/male.{json,bin}'));
      expect(out.toString(), contains('anatomy/female.{json,bin}'));

      final male = AnatomyParser.parse(
        headerJson: File(p.join(dataDir.path, 'anatomy', 'male.json'))
            .readAsStringSync(),
        binary:
            File(p.join(dataDir.path, 'anatomy', 'male.bin')).readAsBytesSync(),
      );
      expect(male.rig, 'body-palm-flat-male');
      expect(male.muscles, orderedEquals(['Biceps', 'Chest', 'Triceps']));
      expect(male.facesForMuscle('Biceps'), orderedEquals([20, 40]));
      expect(male.facesForMuscle('Chest'), orderedEquals([2, 5, 10]));
      expect(male.facesForMuscle('Triceps'), orderedEquals([10, 30]));
      expect(male.musclesForTriangle(10), orderedEquals([1, 2]));

      final female = AnatomyParser.parse(
        headerJson: File(p.join(dataDir.path, 'anatomy', 'female.json'))
            .readAsStringSync(),
        binary: File(p.join(dataDir.path, 'anatomy', 'female.bin'))
            .readAsBytesSync(),
      );
      expect(female.rig, 'body-palm-flat-female');
      expect(female.muscles, orderedEquals(['Biceps', 'Chest', 'Triceps']));
      expect(female.facesForMuscle('Biceps'), orderedEquals([21]));
      expect(female.facesForMuscle('Chest'), orderedEquals([7]));
      expect(female.facesForMuscle('Triceps'), orderedEquals([14]));
    });

    test('supports --sex, --rig-prefix, and respects --force', () async {
      final firstCode = await runDatasetCli(
        [
          'build-anatomy',
          '--dir',
          dataDir.path,
          '--sex',
          'male',
          '--rig-prefix',
          'custom-stand',
        ],
        out: StringBuffer(),
        err: StringBuffer(),
      );
      expect(firstCode, 0);
      expect(
        File(p.join(dataDir.path, 'anatomy', 'female.json')).existsSync(),
        isFalse,
      );

      final jsonFile = File(p.join(dataDir.path, 'anatomy', 'male.json'));
      final parsed1 = AnatomyParser.parse(
        headerJson: jsonFile.readAsStringSync(),
        binary:
            File(p.join(dataDir.path, 'anatomy', 'male.bin')).readAsBytesSync(),
      );
      expect(parsed1.rig, 'custom-stand-male');

      // Overwrite with sentinel to confirm non-force skips existing files.
      await jsonFile.writeAsString('{"sentinel":true}');
      final skipOut = StringBuffer();
      final skipCode = await runDatasetCli(
        ['build-anatomy', '--dir', dataDir.path, '--sex', 'male'],
        out: skipOut,
        err: StringBuffer(),
      );
      expect(skipCode, 0);
      expect(skipOut.toString(), contains('Skipped'));
      expect(jsonFile.readAsStringSync(), '{"sentinel":true}');

      // Passing --force overwrites existing files.
      final forceCode = await runDatasetCli(
        [
          'build-anatomy',
          '--dir',
          dataDir.path,
          '--sex',
          'male',
          '--force',
        ],
        out: StringBuffer(),
        err: StringBuffer(),
      );
      expect(forceCode, 0);
      final parsed2 = AnatomyParser.parse(
        headerJson: jsonFile.readAsStringSync(),
        binary:
            File(p.join(dataDir.path, 'anatomy', 'male.bin')).readAsBytesSync(),
      );
      expect(parsed2.rig, 'body-palm-flat-male');
    });

    test('fails cleanly when --dir, catalog.json, or clips are missing',
        () async {
      final missingErr = StringBuffer();
      expect(
        await runDatasetCli(
          ['build-anatomy', '--dir', p.join(dataDir.path, 'nope')],
          out: StringBuffer(),
          err: missingErr,
        ),
        1,
      );
      expect(missingErr.toString(), contains('does not exist'));

      final emptyDir =
          await Directory.systemTemp.createTemp('ex3d_cli_anatomy_empty_');
      addTearDown(() async {
        if (emptyDir.existsSync()) await emptyDir.delete(recursive: true);
      });
      final noCatErr = StringBuffer();
      expect(
        await runDatasetCli(
          ['build-anatomy', '--dir', emptyDir.path],
          out: StringBuffer(),
          err: noCatErr,
        ),
        1,
      );
      expect(noCatErr.toString(), contains('catalog.json'));

      // Catalog present but no clips on disk.
      await File(p.join(emptyDir.path, 'catalog.json')).writeAsString(
        File(p.join(dataDir.path, 'catalog.json')).readAsStringSync(),
      );
      final noClipsErr = StringBuffer();
      expect(
        await runDatasetCli(
          ['build-anatomy', '--dir', emptyDir.path, '--sex', 'male'],
          out: StringBuffer(),
          err: noClipsErr,
        ),
        1,
      );
      expect(noClipsErr.toString(), contains('No clips found'));
    });
  });

  group('Dataset CLI fetch anatomy support', () {
    late Directory outDir;
    late ({String json, Uint8List bin, String sha256Hex}) rigData;
    late ({String json, Uint8List bin, String sha256Hex}) standRigData;
    late Uint8List benchMaleClip;
    late Uint8List curlMaleClip;
    late String catalogJson;
    late Uint8List maleSkin;

    setUp(() async {
      outDir = await Directory.systemTemp.createTemp('ex3d_cli_fetch_anat_');
      rigData = buildSyntheticRig();
      standRigData = buildSyntheticRig(joints: const ['pelvis', 'clavicleL']);
      maleSkin = Uint8List.fromList([0xFF, 0xD8, 0x01, 0xD9]);

      benchMaleClip = _buildAnatomyClip(
        rigHash: rigData.sha256Hex,
        rig: 'body-grip-male',
        counts: [60, 3],
        faces: [12],
      );
      curlMaleClip = _buildAnatomyClip(
        rigHash: rigData.sha256Hex,
        counts: [60, 6],
        faces: [20, 4],
      );

      catalogJson = jsonEncode([
        {
          'id': 'bench-press',
          'name': 'Bench Press',
          'muscles': [
            {'name': 'Chest', 'share': 1.0},
          ],
          'mistakes': <Object>[],
          'frames': 2,
          'fps': 30,
        },
        {
          'id': 'curl',
          'name': 'Curl',
          'muscles': [
            {'name': 'Biceps', 'share': 1.0},
          ],
          'mistakes': <Object>[],
          'frames': 2,
          'fps': 30,
        },
      ]);
    });

    tearDown(() async {
      if (outDir.existsSync()) {
        await outDir.delete(recursive: true);
      }
    });

    Map<String, Uint8List> baseServerFiles({bool includeStandingRig = true}) {
      return <String, Uint8List>{
        '/data/catalog.json': Uint8List.fromList(utf8.encode(catalogJson)),
        '/data/clips/bench-press-male.bin': benchMaleClip,
        '/data/clips/curl-male.bin': curlMaleClip,
        '/data/rigs/body-grip-male.json':
            Uint8List.fromList(utf8.encode(rigData.json)),
        '/data/rigs/body-grip-male.bin': rigData.bin,
        '/data/rigs/body-male.json':
            Uint8List.fromList(utf8.encode(rigData.json)),
        '/data/rigs/body-male.bin': rigData.bin,
        if (includeStandingRig) ...{
          '/data/rigs/body-palm-flat-male.json':
              Uint8List.fromList(utf8.encode(standRigData.json)),
          '/data/rigs/body-palm-flat-male.bin': standRigData.bin,
        },
        '/data/skins/male.jpg': maleSkin,
      };
    }

    test('downloads remote anatomy/<sex>.{json,bin} when present', () async {
      final remoteAnatomy = AnatomyParser.encode(
        BodyAnatomy(
          rig: 'body-palm-flat-male',
          muscles: const ['Calves'],
          counts: const [2],
          faces: Uint16List.fromList([3, 9]),
        ),
      );
      final serverFiles = baseServerFiles()
        ..['/data/anatomy/male.json'] =
            Uint8List.fromList(utf8.encode(remoteAnatomy.headerJson))
        ..['/data/anatomy/male.bin'] = remoteAnatomy.binary;

      final client = MockClient((request) async {
        final bytes = serverFiles[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final err = StringBuffer();
      final code = await runDatasetCli(
        [
          'fetch',
          '--exercises',
          'bench-press',
          '--sex',
          'male',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: err,
      );

      expect(code, 0, reason: err.toString());
      final parsed = AnatomyParser.parse(
        headerJson: File(p.join(outDir.path, 'anatomy', 'male.json'))
            .readAsStringSync(),
        binary:
            File(p.join(outDir.path, 'anatomy', 'male.bin')).readAsBytesSync(),
      );
      expect(parsed.muscles, ['Calves']);
      expect(parsed.faces, orderedEquals([3, 9]));
    });

    test(
        'succeeds gracefully when remote returns 404 for anatomy/ without --anatomy',
        () async {
      final serverFiles = baseServerFiles();
      final client = MockClient((request) async {
        final bytes = serverFiles[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final err = StringBuffer();
      final code = await runDatasetCli(
        [
          'fetch',
          '--exercises',
          'bench-press',
          '--sex',
          'male',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: err,
      );

      expect(code, 0, reason: err.toString());
      expect(
        File(p.join(outDir.path, 'anatomy', 'male.json')).existsSync(),
        isFalse,
      );
    });

    test(
        'derives anatomy locally and fetches standing rig when --anatomy is passed and remote lacks anatomy/',
        () async {
      final serverFiles = baseServerFiles();
      final client = MockClient((request) async {
        final bytes = serverFiles[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final err = StringBuffer();
      final code = await runDatasetCli(
        [
          'fetch',
          '--exercises',
          'bench-press,curl',
          '--sex',
          'male',
          '--anatomy',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: err,
      );

      expect(code, 0, reason: err.toString());
      expect(
        File(p.join(outDir.path, 'rigs', 'body-palm-flat-male.json'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(p.join(outDir.path, 'rigs', 'body-palm-flat-male.bin'))
            .readAsBytesSync(),
        standRigData.bin,
      );

      final parsed = AnatomyParser.parse(
        headerJson: File(p.join(outDir.path, 'anatomy', 'male.json'))
            .readAsStringSync(),
        binary:
            File(p.join(outDir.path, 'anatomy', 'male.bin')).readAsBytesSync(),
      );
      expect(parsed.rig, 'body-palm-flat-male');
      expect(parsed.muscles, orderedEquals(['Biceps', 'Chest']));
      expect(parsed.facesForMuscle('Biceps'), orderedEquals([4, 20]));
      expect(parsed.facesForMuscle('Chest'), orderedEquals([12]));
    });

    test(
        'derives anatomy on --all when remote lacks anatomy/ and tolerates missing standing rig',
        () async {
      final serverFiles = baseServerFiles(includeStandingRig: false);
      final client = MockClient((request) async {
        final bytes = serverFiles[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final err = StringBuffer();
      final code = await runDatasetCli(
        [
          'fetch',
          '--all',
          '--sex',
          'male',
          '--anatomy',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: err,
      );

      expect(code, 0, reason: err.toString());
      expect(
        File(p.join(outDir.path, 'rigs', 'body-palm-flat-male.json'))
            .existsSync(),
        isFalse,
      );
      final parsed = AnatomyParser.parse(
        headerJson: File(p.join(outDir.path, 'anatomy', 'male.json'))
            .readAsStringSync(),
        binary:
            File(p.join(outDir.path, 'anatomy', 'male.bin')).readAsBytesSync(),
      );
      expect(parsed.muscles, orderedEquals(['Biceps', 'Chest']));
    });

    test(
        'fetch --all without --anatomy synthesizes anatomy, fetches standing rig, and skips faceless clips',
        () async {
      final plankClip = _buildAnatomyClip(
        rigHash: rigData.sha256Hex,
        counts: const [60],
        faces: const [],
        includeFacesSection: false,
      );
      final extendedCatalog = jsonEncode([
        ...jsonDecode(catalogJson) as List<Object?>,
        {
          'id': 'plank',
          'name': 'Plank',
          'muscles': [
            {'name': 'Abs', 'share': 1.0},
          ],
          'mistakes': <Object>[],
          'frames': 2,
          'fps': 30,
        },
      ]);
      final requestedPaths = <String>[];
      final serverFiles = baseServerFiles()
        ..['/data/catalog.json'] =
            Uint8List.fromList(utf8.encode(extendedCatalog))
        ..['/data/clips/plank-male.bin'] = plankClip;

      final client = MockClient((request) async {
        requestedPaths.add(request.url.path);
        final bytes = serverFiles[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final err = StringBuffer();
      final code = await runDatasetCli(
        [
          'fetch',
          '--all',
          '--sex',
          'male',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: err,
      );

      expect(code, 0, reason: err.toString());
      expect(
        requestedPaths.indexOf('/data/anatomy/male.json'),
        lessThan(requestedPaths.indexOf('/data/clips/bench-press-male.bin')),
      );
      expect(
        File(p.join(outDir.path, 'rigs', 'body-palm-flat-male.json'))
            .existsSync(),
        isTrue,
      );
      final parsed = AnatomyParser.parse(
        headerJson: File(p.join(outDir.path, 'anatomy', 'male.json'))
            .readAsStringSync(),
        binary:
            File(p.join(outDir.path, 'anatomy', 'male.bin')).readAsBytesSync(),
      );
      expect(parsed.muscles, orderedEquals(['Biceps', 'Chest']));
    });

    test(
        'fetch --all without --anatomy uses remote anatomy and skips standing rig fetch',
        () async {
      final remoteAnatomy = AnatomyParser.encode(
        BodyAnatomy(
          rig: 'body-palm-flat-male',
          muscles: const ['Calves'],
          counts: const [2],
          faces: Uint16List.fromList([3, 9]),
        ),
      );
      final requestedPaths = <String>[];
      final serverFiles = baseServerFiles()
        ..['/data/anatomy/male.json'] =
            Uint8List.fromList(utf8.encode(remoteAnatomy.headerJson))
        ..['/data/anatomy/male.bin'] = remoteAnatomy.binary;

      final client = MockClient((request) async {
        requestedPaths.add(request.url.path);
        final bytes = serverFiles[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final err = StringBuffer();
      final code = await runDatasetCli(
        [
          'fetch',
          '--all',
          '--sex',
          'male',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: err,
      );

      expect(code, 0, reason: err.toString());
      expect(
        requestedPaths.indexOf('/data/anatomy/male.json'),
        lessThan(requestedPaths.indexOf('/data/clips/bench-press-male.bin')),
      );
      expect(
        requestedPaths,
        isNot(contains('/data/rigs/body-palm-flat-male.json')),
      );
      expect(
        File(p.join(outDir.path, 'rigs', 'body-palm-flat-male.json'))
            .existsSync(),
        isFalse,
      );
      final parsed = AnatomyParser.parse(
        headerJson: File(p.join(outDir.path, 'anatomy', 'male.json'))
            .readAsStringSync(),
        binary:
            File(p.join(outDir.path, 'anatomy', 'male.bin')).readAsBytesSync(),
      );
      expect(parsed.muscles, orderedEquals(['Calves']));
      expect(parsed.faces, orderedEquals([3, 9]));
    });
  });

  group('Dataset CLI upload anatomy cache-control', () {
    test('syncs anatomy/ directory with immutable cache-control', () async {
      final dataDir =
          await Directory.systemTemp.createTemp('ex3d_cli_upload_anat_');
      addTearDown(() async {
        if (dataDir.existsSync()) await dataDir.delete(recursive: true);
      });
      await File(p.join(dataDir.path, 'catalog.json')).writeAsString('[]');
      final anatomyDir = Directory(p.join(dataDir.path, 'anatomy'))
        ..createSync(recursive: true);
      await File(p.join(anatomyDir.path, 'male.json')).writeAsString('{}');
      await File(p.join(anatomyDir.path, 'male.bin')).writeAsBytes([1, 2]);

      final invocations = <({String exe, List<String> args})>[];
      Future<ProcessResult> runner(String exe, List<String> args) async {
        invocations.add((exe: exe, args: args));
        return ProcessResult(1, 0, '', '');
      }

      for (final provider in ['s3', 'gcs']) {
        invocations.clear();
        final code = await runDatasetCli(
          [
            'upload',
            '--dir',
            dataDir.path,
            '--provider',
            provider,
            '--bucket',
            'test-bucket',
          ],
          processRunner: runner,
          out: StringBuffer(),
          err: StringBuffer(),
        );
        expect(code, 0);
        // Only catalog.json is excluded from the immutable directory sync, so
        // anatomy/ files receive defaultAssetCacheControl automatically.
        expect(
          invocations[0].args.join(' '),
          contains('public, max-age=31536000, immutable'),
        );
        expect(invocations[0].args.join(' '), isNot(contains('anatomy')));
      }
    });
  });
}
