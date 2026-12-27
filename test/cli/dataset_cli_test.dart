import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:exercise_player_3d/src/cli/dataset_cli.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../test_helpers.dart';

class _RecordedInvocation {
  const _RecordedInvocation(this.executable, this.arguments);

  final String executable;
  final List<String> arguments;
}

void main() {
  group('Dataset CLI help & top-level parsing', () {
    test('prints top-level usage on --help with exit code 0', () async {
      final out = StringBuffer();
      final err = StringBuffer();

      final code = await runDatasetCli(
        const ['--help'],
        out: out,
        err: err,
      );

      expect(code, 0);
      expect(err.toString(), isEmpty);
      expect(out.toString(), contains('fetch'));
      expect(out.toString(), contains('upload'));
    });

    test('prints fetch usage on fetch --help with exit code 0', () async {
      final out = StringBuffer();
      final err = StringBuffer();

      final code = await runDatasetCli(
        const ['fetch', '--help'],
        out: out,
        err: err,
      );

      expect(code, 0);
      expect(err.toString(), isEmpty);
      expect(out.toString(), contains('--exercises'));
      expect(out.toString(), contains('--all'));
      expect(out.toString(), contains('--out'));
    });

    test('prints upload usage on upload --help with exit code 0', () async {
      final out = StringBuffer();
      final err = StringBuffer();

      final code = await runDatasetCli(
        const ['upload', '--help'],
        out: out,
        err: err,
      );

      expect(code, 0);
      expect(err.toString(), isEmpty);
      expect(out.toString(), contains('--provider'));
      expect(out.toString(), contains('--bucket'));
      expect(out.toString(), contains('--dry-run'));
    });

    test('returns exit code 64 on missing or unknown subcommand', () async {
      final emptyErr = StringBuffer();
      expect(
        await runDatasetCli(const [], out: StringBuffer(), err: emptyErr),
        64,
      );
      expect(emptyErr.toString(), contains('Missing subcommand'));

      final unknownErr = StringBuffer();
      expect(
        await runDatasetCli(
          const ['bogus'],
          out: StringBuffer(),
          err: unknownErr,
        ),
        64,
      );
      expect(unknownErr.toString(), contains('Unknown subcommand'));
    });
  });

  group('Dataset CLI fetch', () {
    late Directory outDir;
    late Uint8List benchMaleClip;
    late Uint8List benchFemaleClip;
    late Uint8List pushUpMaleClip;
    late Uint8List pushUpFemaleClip;
    late Uint8List curlMaleClip;
    late Uint8List curlFemaleClip;
    late ({String json, Uint8List bin, String sha256Hex}) rigData;
    late ({String json, Uint8List bin}) eqData;
    late String catalogJson;
    late Uint8List maleSkin;
    late Uint8List femaleSkin;

    setUp(() async {
      outDir = await Directory.systemTemp.createTemp('ex3d_cli_fetch_test_');
      rigData = buildSyntheticRig();
      eqData = buildSyntheticEquipment();
      maleSkin = Uint8List.fromList([0xFF, 0xD8, 0x01, 0xD9]);
      femaleSkin = Uint8List.fromList([0xFF, 0xD8, 0x02, 0xD9]);

      benchMaleClip = buildSyntheticClip(
        rigHash: rigData.sha256Hex,
        prop: 'bar-heavy',
        stationary: 'bench-flat',
        pieces: [
          ['gym-rack', 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],
        ],
        rigid: ['plate-20kg'],
      );
      benchFemaleClip = buildSyntheticClip(
        rigHash: rigData.sha256Hex,
        rig: 'body-grip-female',
        prop: 'bar-heavy',
        stationary: 'bench-flat',
        pieces: [
          ['gym-rack', 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],
        ],
        rigid: ['plate-20kg'],
      );
      pushUpMaleClip = buildSyntheticClip(
        rigHash: rigData.sha256Hex,
        rig: 'body-male',
      );
      pushUpFemaleClip = buildSyntheticClip(
        rigHash: rigData.sha256Hex,
        rig: 'body-female',
      );
      curlMaleClip = buildSyntheticClip(
        rigHash: rigData.sha256Hex,
        rig: 'body-male',
        prop: 'dumbbell',
      );
      curlFemaleClip = buildSyntheticClip(
        rigHash: rigData.sha256Hex,
        rig: 'body-female',
        prop: 'dumbbell',
      );

      catalogJson = jsonEncode([
        {
          'id': 'barbell-bench-press',
          'name': 'Barbell Bench Press',
          'muscles': [
            {'name': 'Chest', 'share': 1.0},
          ],
          'mistakes': <Object>[],
          'frames': 2,
          'fps': 30,
        },
        {
          'id': 'push-up',
          'name': 'Push-Up',
          'muscles': [
            {'name': 'Chest', 'share': 1.0},
          ],
          'mistakes': <Object>[],
          'frames': 2,
          'fps': 30,
        },
        {
          'id': 'dumbbell-curl',
          'name': 'Dumbbell Curl',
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

    Map<String, Uint8List> buildServerFiles({
      bool includeParentLicense = true,
      bool includeAnatomy = true,
    }) {
      return <String, Uint8List>{
        if (includeParentLicense)
          '/LICENSE': Uint8List.fromList(utf8.encode('MIT License\n')),
        if (includeAnatomy) ...{
          '/data/anatomy/male.json': Uint8List.fromList(
            utf8.encode(
              '{"rig":"body-palm-flat-male","muscles":[],"counts":[],"layout":{"faces":[0,0]}}',
            ),
          ),
          '/data/anatomy/male.bin': Uint8List(0),
          '/data/anatomy/female.json': Uint8List.fromList(
            utf8.encode(
              '{"rig":"body-palm-flat-female","muscles":[],"counts":[],"layout":{"faces":[0,0]}}',
            ),
          ),
          '/data/anatomy/female.bin': Uint8List(0),
        },
        '/data/catalog.json': Uint8List.fromList(utf8.encode(catalogJson)),
        '/data/clips/barbell-bench-press-male.bin': benchMaleClip,
        '/data/clips/barbell-bench-press-female.bin': benchFemaleClip,
        '/data/clips/push-up-male.bin': pushUpMaleClip,
        '/data/clips/push-up-female.bin': pushUpFemaleClip,
        '/data/clips/dumbbell-curl-male.bin': curlMaleClip,
        '/data/clips/dumbbell-curl-female.bin': curlFemaleClip,
        '/data/rigs/body-grip-male.json':
            Uint8List.fromList(utf8.encode(rigData.json)),
        '/data/rigs/body-grip-male.bin': rigData.bin,
        '/data/rigs/body-grip-female.json':
            Uint8List.fromList(utf8.encode(rigData.json)),
        '/data/rigs/body-grip-female.bin': rigData.bin,
        '/data/rigs/body-male.json':
            Uint8List.fromList(utf8.encode(rigData.json)),
        '/data/rigs/body-male.bin': rigData.bin,
        '/data/rigs/body-female.json':
            Uint8List.fromList(utf8.encode(rigData.json)),
        '/data/rigs/body-female.bin': rigData.bin,
        '/data/equipment/bar-heavy.json':
            Uint8List.fromList(utf8.encode(eqData.json)),
        '/data/equipment/bar-heavy.bin': eqData.bin,
        '/data/equipment/bench-flat.json':
            Uint8List.fromList(utf8.encode(eqData.json)),
        '/data/equipment/bench-flat.bin': eqData.bin,
        '/data/equipment/gym-rack.json':
            Uint8List.fromList(utf8.encode(eqData.json)),
        '/data/equipment/gym-rack.bin': eqData.bin,
        '/data/equipment/plate-20kg.json':
            Uint8List.fromList(utf8.encode(eqData.json)),
        '/data/equipment/plate-20kg.bin': eqData.bin,
        '/data/equipment/dumbbell.json':
            Uint8List.fromList(utf8.encode(eqData.json)),
        '/data/equipment/dumbbell.bin': eqData.bin,
        '/data/equipment/gym3d-LICENSE.txt':
            Uint8List.fromList(utf8.encode('gym3d CC0/MIT notice\n')),
        '/data/skins/male.jpg': maleSkin,
        '/data/skins/female.jpg': femaleSkin,
      };
    }

    test(
        'resolves subset dependencies, preserves catalog order, and fetches licenses',
        () async {
      final serverFiles = buildServerFiles();
      final requestedPaths = <String>[];
      final client = MockClient((request) async {
        requestedPaths.add(request.url.path);
        final bytes = serverFiles[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runDatasetCli(
        [
          'fetch',
          // Deliberately reversed order vs catalog.json.
          '--exercises',
          'dumbbell-curl,barbell-bench-press',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data',
        ],
        httpClient: client,
        out: out,
        err: err,
      );

      expect(code, 0, reason: err.toString());
      expect(err.toString(), isEmpty);

      // Filtered catalog preserves original catalog order.
      final filteredCatalog = jsonDecode(
        File(p.join(outDir.path, 'catalog.json')).readAsStringSync(),
      ) as List<Object?>;
      expect(
        filteredCatalog
            .cast<Map<String, Object?>>()
            .map((e) => e['id'])
            .toList(),
        ['barbell-bench-press', 'dumbbell-curl'],
      );

      // Clips: both sexes fetched by default; unselected push-up omitted.
      expect(
        File(p.join(outDir.path, 'clips', 'barbell-bench-press-male.bin'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(p.join(outDir.path, 'clips', 'barbell-bench-press-female.bin'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(p.join(outDir.path, 'clips', 'dumbbell-curl-male.bin'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(p.join(outDir.path, 'clips', 'dumbbell-curl-female.bin'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(p.join(outDir.path, 'clips', 'push-up-male.bin')).existsSync(),
        isFalse,
      );

      // Rigs resolved from TTF1 headers.
      for (final rig in [
        'body-grip-male',
        'body-grip-female',
        'body-male',
        'body-female',
      ]) {
        expect(
          File(p.join(outDir.path, 'rigs', '$rig.json')).existsSync(),
          isTrue,
        );
        expect(
          File(p.join(outDir.path, 'rigs', '$rig.bin')).existsSync(),
          isTrue,
        );
      }

      // Equipment resolved across prop, stationary, pieces, rigid.
      for (final eq in [
        'bar-heavy',
        'bench-flat',
        'gym-rack',
        'plate-20kg',
        'dumbbell',
      ]) {
        expect(
          File(p.join(outDir.path, 'equipment', '$eq.json')).existsSync(),
          isTrue,
        );
        expect(
          File(p.join(outDir.path, 'equipment', '$eq.bin')).existsSync(),
          isTrue,
        );
      }

      // Skins & licenses.
      expect(
        File(p.join(outDir.path, 'skins', 'male.jpg')).readAsBytesSync(),
        maleSkin,
      );
      expect(
        File(p.join(outDir.path, 'skins', 'female.jpg')).readAsBytesSync(),
        femaleSkin,
      );
      expect(
        File(p.join(outDir.path, 'LICENSE')).readAsStringSync(),
        'MIT License\n',
      );
      expect(
        File(p.join(outDir.path, 'equipment', 'gym3d-LICENSE.txt'))
            .readAsStringSync(),
        'gym3d CC0/MIT notice\n',
      );
    });

    test(
        'omits gym3d-LICENSE.txt when no gym-* equipment is referenced and tolerates missing parent LICENSE',
        () async {
      final serverFiles = buildServerFiles(includeParentLicense: false);
      final requestedPaths = <String>[];
      final client = MockClient((request) async {
        requestedPaths.add(request.url.path);
        final bytes = serverFiles[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final code = await runDatasetCli(
        [
          'fetch',
          '--exercises',
          'push-up',
          '--sex',
          'male',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: StringBuffer(),
      );

      expect(code, 0);
      expect(
        File(p.join(outDir.path, 'equipment', 'gym3d-LICENSE.txt'))
            .existsSync(),
        isFalse,
      );
      expect(
        requestedPaths,
        isNot(contains('/data/equipment/gym3d-LICENSE.txt')),
      );
      expect(File(p.join(outDir.path, 'LICENSE')).existsSync(), isFalse);
      expect(
        File(p.join(outDir.path, 'skins', 'male.jpg')).existsSync(),
        isTrue,
      );
      expect(
        File(p.join(outDir.path, 'skins', 'female.jpg')).existsSync(),
        isFalse,
      );
    });

    test('supports --all and --sex female', () async {
      final serverFiles = buildServerFiles();
      final client = MockClient((request) async {
        final bytes = serverFiles[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final code = await runDatasetCli(
        [
          'fetch',
          '--all',
          '--sex',
          'female',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: StringBuffer(),
      );

      expect(code, 0);
      final filteredCatalog = jsonDecode(
        File(p.join(outDir.path, 'catalog.json')).readAsStringSync(),
      ) as List<Object?>;
      expect(filteredCatalog, hasLength(3));
      expect(
        File(p.join(outDir.path, 'clips', 'push-up-female.bin')).existsSync(),
        isTrue,
      );
      expect(
        File(p.join(outDir.path, 'clips', 'push-up-male.bin')).existsSync(),
        isFalse,
      );
      expect(
        File(p.join(outDir.path, 'skins', 'female.jpg')).existsSync(),
        isTrue,
      );
      expect(
        File(p.join(outDir.path, 'skins', 'male.jpg')).existsSync(),
        isFalse,
      );
    });

    test(
        'skips existing files by default and overwrites when --force is passed',
        () async {
      final serverFiles = buildServerFiles();
      final requestedPaths = <String>[];
      final client = MockClient((request) async {
        requestedPaths.add(request.url.path);
        final bytes = serverFiles[request.url.path];
        if (bytes == null) return http.Response('Not Found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final firstCode = await runDatasetCli(
        [
          'fetch',
          '--exercises',
          'dumbbell-curl',
          '--sex',
          'male',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: StringBuffer(),
      );
      expect(firstCode, 0);
      expect(requestedPaths.length, greaterThan(1));

      // Second run without --force skips all already-downloaded asset files.
      requestedPaths.clear();
      final secondCode = await runDatasetCli(
        [
          'fetch',
          '--exercises',
          'dumbbell-curl',
          '--sex',
          'male',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: StringBuffer(),
      );
      expect(secondCode, 0);
      expect(requestedPaths, ['/data/catalog.json']);

      // Mutate upstream skin bytes and verify --force overwrites cached copy.
      final updatedSkin = Uint8List.fromList([0xFF, 0xD8, 0x99, 0xD9]);
      serverFiles['/data/skins/male.jpg'] = updatedSkin;
      requestedPaths.clear();

      final thirdCode = await runDatasetCli(
        [
          'fetch',
          '--exercises',
          'dumbbell-curl',
          '--sex',
          'male',
          '--force',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: StringBuffer(),
      );
      expect(thirdCode, 0);
      expect(requestedPaths, contains('/data/skins/male.jpg'));
      expect(
        File(p.join(outDir.path, 'skins', 'male.jpg')).readAsBytesSync(),
        updatedSkin,
      );
    });

    test('fails fast on unknown exercise ID without downloading clips',
        () async {
      final serverFiles = buildServerFiles();
      final requestedPaths = <String>[];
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
          '--exercises',
          'push-up,does-not-exist',
          '--out',
          outDir.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: err,
      );

      expect(code, isNot(0));
      expect(err.toString(), contains('does-not-exist'));
      expect(requestedPaths, ['/data/catalog.json']);
    });

    test('rejects invalid fetch flags without network calls', () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('Not Found', 404);
      });

      for (final badArgs in <List<String>>[
        ['fetch', '--out', outDir.path],
        ['fetch', '--all', '--exercises', 'push-up', '--out', outDir.path],
        ['fetch', '--all'],
        ['fetch', '--all', '--out', outDir.path, '--sex', 'other'],
        ['fetch', '--all', '--out', outDir.path, '--base-url', 'not-a-url'],
        ['fetch', '--all', '--out', outDir.path, '--unknown-flag'],
      ]) {
        final err = StringBuffer();
        final code = await runDatasetCli(
          badArgs,
          httpClient: client,
          out: StringBuffer(),
          err: err,
        );
        expect(code, 64, reason: 'Expected 64 for args: $badArgs');
        expect(err.toString(), isNotEmpty);
      }
      expect(calls, 0);
    });

    test('rejects traversal id in catalog.json without writing outside outDir',
        () async {
      final parentDir =
          await Directory.systemTemp.createTemp('ex3d_cli_traversal_cat_');
      addTearDown(() async {
        if (parentDir.existsSync()) await parentDir.delete(recursive: true);
      });
      final nestedOut = Directory(p.join(parentDir.path, 'out'));
      final badCatalog = jsonEncode([
        {
          'id': '../escape',
          'name': 'Escape',
          'muscles': <Object>[],
          'mistakes': <Object>[],
          'frames': 2,
          'fps': 30,
        },
      ]);
      final client = MockClient((request) async {
        if (request.url.path == '/data/catalog.json') {
          return http.Response(badCatalog, 200);
        }
        return http.Response.bytes(pushUpMaleClip, 200);
      });

      final err = StringBuffer();
      final code = await runDatasetCli(
        [
          'fetch',
          '--all',
          '--sex',
          'male',
          '--out',
          nestedOut.path,
          '--base-url',
          'https://cdn.example.com/data/',
        ],
        httpClient: client,
        out: StringBuffer(),
        err: err,
      );

      expect(code, isNot(0));
      expect(err.toString(), contains('Invalid catalog exercise ID'));
      expect(parentDir.listSync(), isEmpty);
    });

    test(
        'rejects traversal rig and equipment names in TTF1 headers without writing outside outDir',
        () async {
      final cases = <String, Uint8List>{
        'rig': buildSyntheticClip(
          rigHash: rigData.sha256Hex,
          rig: '../../evil',
        ),
        'prop': buildSyntheticClip(
          rigHash: rigData.sha256Hex,
          prop: '../../evil',
        ),
        'stationary': buildSyntheticClip(
          rigHash: rigData.sha256Hex,
          stationary: '../../evil',
        ),
        'pieces': buildSyntheticClip(
          rigHash: rigData.sha256Hex,
          pieces: [
            ['../../evil', 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],
          ],
        ),
        'rigid': buildSyntheticClip(
          rigHash: rigData.sha256Hex,
          rigid: ['../../evil'],
        ),
      };

      for (final entry in cases.entries) {
        final parentDir =
            await Directory.systemTemp.createTemp('ex3d_cli_traversal_hdr_');
        addTearDown(() async {
          if (parentDir.existsSync()) await parentDir.delete(recursive: true);
        });
        final nestedOut = Directory(p.join(parentDir.path, 'sub', 'out'));
        final serverFiles = buildServerFiles();
        serverFiles['/data/clips/push-up-male.bin'] = entry.value;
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
            'push-up',
            '--sex',
            'male',
            '--out',
            nestedOut.path,
            '--base-url',
            'https://cdn.example.com/data/',
          ],
          httpClient: client,
          out: StringBuffer(),
          err: err,
        );

        expect(code, isNot(0), reason: 'Expected failure for ${entry.key}');
        expect(err.toString(), contains('../../evil'));
        expect(
          parentDir.listSync().map((e) => p.basename(e.path)).toList(),
          ['sub'],
          reason: 'Unexpected write outside outDir for ${entry.key}',
        );
      }
    });

    test('fails cleanly on invalid TTF1 magic bytes and malformed header JSON',
        () async {
      final invalidClips = <String, ({Uint8List bytes, String expected})>{
        'magic': (
          bytes: Uint8List.fromList(List<int>.filled(32, 0x41)),
          expected: 'Invalid TTF1 magic bytes',
        ),
        'json': (
          bytes: () {
            final bytes = Uint8List(32);
            bytes[0] = 0x54;
            bytes[1] = 0x54;
            bytes[2] = 0x46;
            bytes[3] = 0x31;
            ByteData.sublistView(bytes, 4, 8).setUint32(0, 32, Endian.little);
            final badJson = utf8.encode('{not-json');
            bytes
              ..setRange(8, 8 + badJson.length, badJson)
              ..fillRange(8 + badJson.length, 32, 0x20);
            return bytes;
          }(),
          expected: 'Unexpected',
        ),
      };

      for (final entry in invalidClips.entries) {
        final caseDir =
            await Directory.systemTemp.createTemp('ex3d_cli_bad_ttf1_');
        addTearDown(() async {
          if (caseDir.existsSync()) await caseDir.delete(recursive: true);
        });
        final serverFiles = buildServerFiles();
        serverFiles['/data/clips/push-up-male.bin'] = entry.value.bytes;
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
            'push-up',
            '--sex',
            'male',
            '--out',
            caseDir.path,
            '--base-url',
            'https://cdn.example.com/data/',
          ],
          httpClient: client,
          out: StringBuffer(),
          err: err,
        );

        expect(code, isNot(0), reason: 'Expected failure for ${entry.key}');
        expect(err.toString(), contains(entry.value.expected));
      }
    });

    test('fails cleanly on HTTP 404 during fetch', () async {
      final serverFiles = buildServerFiles()
        ..remove('/data/clips/push-up-male.bin');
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
          'push-up',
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

      expect(code, isNot(0));
      expect(err.toString(), contains('404'));
    });
  });

  group('Dataset CLI upload', () {
    late Directory dataDir;

    setUp(() async {
      dataDir = await Directory.systemTemp.createTemp('ex3d_cli_upload_test_');
      await File(p.join(dataDir.path, 'catalog.json')).writeAsString('[]');
    });

    tearDown(() async {
      if (dataDir.existsSync()) {
        await dataDir.delete(recursive: true);
      }
    });

    test('builds aws s3 sync and cp commands for s3 provider', () async {
      final invocations = <_RecordedInvocation>[];
      Future<ProcessResult> runner(String exe, List<String> args) async {
        invocations.add(_RecordedInvocation(exe, args));
        return ProcessResult(1, 0, '', '');
      }

      final out = StringBuffer();
      final err = StringBuffer();
      final code = await runDatasetCli(
        [
          'upload',
          '--dir',
          dataDir.path,
          '--provider',
          's3',
          '--bucket',
          'my-assets',
        ],
        processRunner: runner,
        out: out,
        err: err,
      );

      expect(code, 0, reason: err.toString());
      expect(invocations, hasLength(2));
      expect(invocations[0].executable, 'aws');
      expect(invocations[0].arguments, [
        's3',
        'sync',
        dataDir.path,
        's3://my-assets',
        '--exclude',
        'catalog.json',
        '--cache-control',
        'public, max-age=31536000, immutable',
      ]);
      expect(invocations[1].executable, 'aws');
      expect(invocations[1].arguments, [
        's3',
        'cp',
        p.join(dataDir.path, 'catalog.json'),
        's3://my-assets/catalog.json',
        '--cache-control',
        'public, max-age=300',
        '--content-type',
        'application/json',
      ]);
    });

    test(
        'builds aws commands with --endpoint-url, --prefix, --cache-control, and --dryrun for r2',
        () async {
      final invocations = <_RecordedInvocation>[];
      Future<ProcessResult> runner(String exe, List<String> args) async {
        invocations.add(_RecordedInvocation(exe, args));
        return ProcessResult(1, 0, '', '');
      }

      final code = await runDatasetCli(
        [
          'upload',
          '--dir',
          dataDir.path,
          '--provider',
          'r2',
          '--bucket',
          'r2-bucket',
          '--prefix',
          '/exercises/v1/',
          '--endpoint',
          'https://acct.r2.cloudflarestorage.com',
          '--cache-control',
          'public, max-age=86400',
          '--dry-run',
        ],
        processRunner: runner,
        out: StringBuffer(),
        err: StringBuffer(),
      );

      expect(code, 0);
      expect(invocations, hasLength(2));
      expect(invocations[0].executable, 'aws');
      expect(invocations[0].arguments, [
        's3',
        'sync',
        dataDir.path,
        's3://r2-bucket/exercises/v1',
        '--exclude',
        'catalog.json',
        '--cache-control',
        'public, max-age=86400',
        '--endpoint-url',
        'https://acct.r2.cloudflarestorage.com',
        '--dryrun',
      ]);
      expect(invocations[1].executable, 'aws');
      expect(invocations[1].arguments, [
        's3',
        'cp',
        p.join(dataDir.path, 'catalog.json'),
        's3://r2-bucket/exercises/v1/catalog.json',
        '--cache-control',
        'public, max-age=300',
        '--content-type',
        'application/json',
        '--endpoint-url',
        'https://acct.r2.cloudflarestorage.com',
        '--dryrun',
      ]);
    });

    test('builds gcloud storage rsync and cp commands for gcs and firebase',
        () async {
      for (final provider in ['gcs', 'firebase']) {
        final invocations = <_RecordedInvocation>[];
        Future<ProcessResult> runner(String exe, List<String> args) async {
          invocations.add(_RecordedInvocation(exe, args));
          return ProcessResult(1, 0, '', '');
        }

        final code = await runDatasetCli(
          [
            'upload',
            '--dir',
            dataDir.path,
            '--provider',
            provider,
            '--bucket',
            'my-gs-bucket',
            '--prefix',
            'exercises',
            '--dry-run',
          ],
          processRunner: runner,
          out: StringBuffer(),
          err: StringBuffer(),
        );

        expect(code, 0);
        expect(invocations, hasLength(2));
        expect(invocations[0].executable, 'gcloud');
        expect(invocations[0].arguments, [
          'storage',
          'rsync',
          '-r',
          r'--exclude=^catalog\.json$',
          '--cache-control=public, max-age=31536000, immutable',
          '--dry-run',
          dataDir.path,
          'gs://my-gs-bucket/exercises',
        ]);
        expect(invocations[1].executable, 'gcloud');
        expect(invocations[1].arguments, [
          'storage',
          'cp',
          '--cache-control=public, max-age=300',
          '--content-type=application/json',
          '--dry-run',
          p.join(dataDir.path, 'catalog.json'),
          'gs://my-gs-bucket/exercises/catalog.json',
        ]);
      }
    });

    test(
        'validates <local-data-dir> contains catalog.json before running tools',
        () async {
      final emptyDir =
          await Directory.systemTemp.createTemp('ex3d_cli_empty_upload_');
      addTearDown(() async {
        if (emptyDir.existsSync()) await emptyDir.delete(recursive: true);
      });

      var called = false;
      Future<ProcessResult> runner(String exe, List<String> args) async {
        called = true;
        return ProcessResult(1, 0, '', '');
      }

      final err = StringBuffer();
      final code = await runDatasetCli(
        [
          'upload',
          '--dir',
          emptyDir.path,
          '--provider',
          's3',
          '--bucket',
          'my-bucket',
        ],
        processRunner: runner,
        out: StringBuffer(),
        err: err,
      );

      expect(code, isNot(0));
      expect(called, isFalse);
      expect(err.toString(), contains('catalog.json'));
    });

    test('returns actionable error when aws or gcloud binary is missing',
        () async {
      Future<ProcessResult> missingRunner(String exe, List<String> args) {
        throw ProcessException(exe, args, 'No such file or directory', 2);
      }

      final awsErr = StringBuffer();
      final awsCode = await runDatasetCli(
        [
          'upload',
          '--dir',
          dataDir.path,
          '--provider',
          's3',
          '--bucket',
          'my-bucket',
        ],
        processRunner: missingRunner,
        out: StringBuffer(),
        err: awsErr,
      );
      expect(awsCode, isNot(0));
      expect(awsErr.toString(), contains('aws'));

      final gcloudErr = StringBuffer();
      final gcloudCode = await runDatasetCli(
        [
          'upload',
          '--dir',
          dataDir.path,
          '--provider',
          'gcs',
          '--bucket',
          'my-bucket',
        ],
        processRunner: missingRunner,
        out: StringBuffer(),
        err: gcloudErr,
      );
      expect(gcloudCode, isNot(0));
      expect(gcloudErr.toString(), contains('gcloud'));
    });

    test('rejects invalid upload flags without running processes', () async {
      var called = false;
      Future<ProcessResult> runner(String exe, List<String> args) async {
        called = true;
        return ProcessResult(1, 0, '', '');
      }

      for (final badArgs in <List<String>>[
        ['upload', '--provider', 's3', '--bucket', 'b'],
        ['upload', '--dir', dataDir.path, '--bucket', 'b'],
        ['upload', '--dir', dataDir.path, '--provider', 's3'],
        [
          'upload',
          '--dir',
          dataDir.path,
          '--provider',
          'azure',
          '--bucket',
          'b',
        ],
        ['upload', '--dir', dataDir.path, '--provider', 'r2', '--bucket', 'b'],
        [
          'upload',
          '--dir',
          dataDir.path,
          '--provider',
          'gcs',
          '--bucket',
          'b',
          '--endpoint',
          'https://example.com',
        ],
        [
          'upload',
          '--dir',
          dataDir.path,
          '--provider',
          's3',
          '--bucket',
          'b',
          '--prefix',
          '../evil',
        ],
        [
          'upload',
          '--dir',
          dataDir.path,
          '--provider',
          's3',
          '--bucket',
          'b',
          '--prefix',
          'exercises/../evil',
        ],
        [
          'upload',
          '--dir',
          dataDir.path,
          '--provider',
          's3',
          '--bucket',
          'b',
          '--prefix',
          './exercises',
        ],
        [
          'upload',
          '--dir',
          dataDir.path,
          '--provider',
          's3',
          '--bucket',
          'b',
          '--bogus',
        ],
      ]) {
        final err = StringBuffer();
        final code = await runDatasetCli(
          badArgs,
          processRunner: runner,
          out: StringBuffer(),
          err: err,
        );
        expect(code, 64, reason: 'Expected 64 for args: $badArgs');
        expect(err.toString(), isNotEmpty);
      }
      expect(called, isFalse);
    });

    test('propagates non-zero exit code from external CLI', () async {
      Future<ProcessResult> failingRunner(String exe, List<String> args) async {
        return ProcessResult(1, 2, '', 'AccessDenied\n');
      }

      final err = StringBuffer();
      final code = await runDatasetCli(
        [
          'upload',
          '--dir',
          dataDir.path,
          '--provider',
          's3',
          '--bucket',
          'my-bucket',
        ],
        processRunner: failingRunner,
        out: StringBuffer(),
        err: err,
      );

      expect(code, 2);
      expect(err.toString(), contains('AccessDenied'));
    });
  });
}
