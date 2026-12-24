import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/eval/animation_validator.dart';
import '../../tool/eval/contact_sheet_renderer.dart';
import '../../tool/eval/eval_config.dart';
import '../../tool/eval/eval_sweep.dart';
import '../test_helpers.dart';

class _TrackingDataSource extends MemoryExerciseDataSource {
  _TrackingDataSource({
    super.catalog,
    super.clips,
    super.rigs,
    super.skins,
    this.failRigOnce,
  });

  final List<String> loadedRigs = <String>[];
  String? failRigOnce;

  @override
  Future<ExerciseRig> loadRig(String rigName, {String? expectedSha256}) {
    loadedRigs.add(rigName);
    if (failRigOnce == rigName) {
      failRigOnce = null;
      return Future<ExerciseRig>.error(
        const ExerciseDataException('transient rig load failure'),
      );
    }
    return super.loadRig(rigName, expectedSha256: expectedSha256);
  }
}

Uint8List _buildModeClip({
  required String rigHash,
  required String rig,
  required double goodStretchX,
  double? flareStretchX,
  int jointCount = 2,
}) {
  final depth = Float32List.fromList([0.0, 1.0]);

  Float32List buildPoses(double stretchX) {
    final buf = Float32List(2 * jointCount * 12);
    for (var pose = 0; pose < 2; pose++) {
      for (var j = 0; j < jointCount; j++) {
        final base = (pose * jointCount + j) * 12;
        buf[base + 0] = 1;
        buf[base + 5] = 1;
        buf[base + 10] = 1;
        // Bone 1 moves v2 along X on pose 1 to stretch edges connected to v0/v1.
        if (pose == 1 && j == 1) {
          buf[base + 3] = stretchX;
        }
      }
    }
    return buf;
  }

  final good = buildPoses(goodStretchX);
  final flare = flareStretchX != null ? buildPoses(flareStretchX) : null;

  final faces = Uint16List.fromList([0]);
  final elbowsL = Uint16List.fromList([1]);
  final elbowsR = Uint16List.fromList([2]);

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
  if (flare != null) {
    addSection('flare', flare);
  }
  addSection('faces', faces, align: 2);
  addSection('elbowsL', elbowsL, align: 2);
  addSection('elbowsR', elbowsR, align: 2);

  return buildSyntheticTtf1(
    header: <String, Object?>{
      'rig': rig,
      'rigHash': rigHash,
      'fps': 30,
      'steps': [
        [0],
      ],
      'paths': <String, String>{
        'good': 'good',
        if (flare != null) 'flare': 'flare',
      },
      'counts': [0, 3],
      'colors': [0xBDC6C7, 0xFF5A4E],
      'camera': {
        'center': [0.0, 0.5, 0.0],
        'from': [0.0, 0.2, 2.0],
        'height': 2.0,
        'width': 2.0,
      },
      'bounds': [
        [-20.0, -20.0, -20.0],
        [20.0, 20.0, 20.0],
      ],
      'shadows': [
        [0.0, 0.0, 0.2, 0.1],
      ],
      'layout': layout,
    },
    payload: builder.toBytes(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EvalConfig.parse', () {
    test('parses --all with defaults', () {
      final config = EvalConfig.parse(['--all']);
      expect(config.selectionMode, EvalSelectionMode.all);
      expect(config.exerciseIds, isEmpty);
      expect(config.sexFilter, EvalSexFilter.both);
      expect(config.modesFilter, EvalModesFilter.all);
      expect(config.renderMode, EvalRenderMode.failed);
      expect(config.baseUrl, EvalConfig.defaultBaseUrl);
      expect(config.cacheDir, EvalConfig.defaultCacheDir);
      expect(config.outDir, EvalConfig.defaultOutDir);
      expect(config.frameStride, 1);
      expect(config.failOnWarning, isFalse);
      expect(config.showHelp, isFalse);
    });

    test('parses --rig-sample and explicit options', () {
      final config = EvalConfig.parse([
        '--rig-sample',
        '--sex',
        'female',
        '--modes=good',
        '--render=all',
        '--base-url',
        'https://example.com/assets/',
        '--cache-dir',
        '/tmp/cache',
        '--out-dir=build/custom',
        '--frame-stride',
        '3',
        '--fail-on-warning',
      ]);

      expect(config.selectionMode, EvalSelectionMode.rigSample);
      expect(config.sexFilter, EvalSexFilter.female);
      expect(config.modesFilter, EvalModesFilter.good);
      expect(config.renderMode, EvalRenderMode.all);
      expect(config.baseUrl, 'https://example.com/assets/');
      expect(config.cacheDir, '/tmp/cache');
      expect(config.outDir, 'build/custom');
      expect(config.frameStride, 3);
      expect(config.failOnWarning, isTrue);
    });

    test('parses repeatable and comma-separated --exercise IDs', () {
      final config = EvalConfig.parse([
        '--exercise',
        'squat,bench-press',
        '--exercise=deadlift,squat',
      ]);

      expect(config.selectionMode, EvalSelectionMode.exercise);
      expect(config.exerciseIds, ['squat', 'bench-press', 'deadlift']);
    });

    test('returns showHelp on --help or -h without selection flag', () {
      expect(EvalConfig.parse(['--help']).showHelp, isTrue);
      expect(EvalConfig.parse(['-h']).showHelp, isTrue);
    });

    test('round-trips through JSON', () {
      final original = EvalConfig.parse([
        '--exercise',
        'barbell-bench-press',
        '--sex',
        'male',
        '--modes',
        'good',
        '--render',
        'none',
        '--frame-stride',
        '2',
        '--fail-on-warning',
      ]);

      final json = original.toJson();
      expect(json.containsKey('showHelp'), isFalse);
      final restored = EvalConfig.fromJson(json);
      expect(restored.selectionMode, original.selectionMode);
      expect(restored.exerciseIds, original.exerciseIds);
      expect(restored.sexFilter, original.sexFilter);
      expect(restored.modesFilter, original.modesFilter);
      expect(restored.renderMode, original.renderMode);
      expect(restored.baseUrl, original.baseUrl);
      expect(restored.cacheDir, original.cacheDir);
      expect(restored.outDir, original.outDir);
      expect(restored.frameStride, original.frameStride);
      expect(restored.failOnWarning, original.failOnWarning);
      expect(restored.showHelp, isFalse);
    });

    test('rejects invalid flag combinations and values', () {
      expect(() => EvalConfig.parse([]), throwsFormatException);
      expect(
        () => EvalConfig.parse(['--all', '--rig-sample']),
        throwsFormatException,
      );
      expect(
        () => EvalConfig.parse(['--exercise', 'squat', '--all']),
        throwsFormatException,
      );
      expect(
        () => EvalConfig.parse(['--exercise', 'squat,,bench']),
        throwsFormatException,
      );
      expect(
        () => EvalConfig.parse(['--all', '--sex', 'invalid']),
        throwsFormatException,
      );
      expect(
        () => EvalConfig.parse(['--all', '--modes', 'bad']),
        throwsFormatException,
      );
      expect(
        () => EvalConfig.parse(['--all', '--render', 'some']),
        throwsFormatException,
      );
      expect(
        () => EvalConfig.parse(['--all', '--frame-stride', '0']),
        throwsFormatException,
      );
      expect(
        () => EvalConfig.parse(['--all', '--frame-stride', 'abc']),
        throwsFormatException,
      );
      expect(
        () => EvalConfig.parse(['--all', '--base-url', 'not-a-url']),
        throwsFormatException,
      );
      expect(
        () => EvalConfig.parse(['--all', '--unknown']),
        throwsFormatException,
      );
      expect(
        () => EvalConfig.parse(['--all', 'positional']),
        throwsFormatException,
      );
      expect(
        () => EvalConfig.parse(['--exercise']),
        throwsFormatException,
      );
    });
  });

  group('EvalSweep', () {
    late Directory tempOut;
    final rigA = buildSyntheticRig();
    final rigB =
        buildSyntheticRig(joints: const ['pelvis', 'upperL', 'upperR']);
    final fakeSkin = Uint8List(0);
    const smallRenderer = ContactSheetRenderer(
      tileWidth: 120,
      tileHeight: 120,
      captionHeight: 18,
    );

    setUp(() async {
      tempOut = await Directory.systemTemp.createTemp('eval_sweep_test_');
    });

    tearDown(() async {
      if (tempOut.existsSync()) {
        await tempOut.delete(recursive: true);
      }
    });

    test(
        'passes clean clip, writes reports, and renders all sheets when requested',
        () async {
      final cleanClip = _buildModeClip(
        rigHash: rigA.sha256Hex,
        rig: 'rig-a',
        goodStretchX: 0,
        flareStretchX: 0.1,
      );
      final ds = MemoryExerciseDataSource(
        catalog: CatalogParser.parseJson(
          jsonEncode([
            {
              'id': 'clean-press',
              'name': 'Clean Press',
              'muscles': [
                {'name': 'Chest', 'share': 1.0},
              ],
              'mistakes': [
                {'id': 'flare', 'region': 'elbows', 'label': 'Elbow flare'},
              ],
              'frames': 2,
              'fps': 30,
            },
          ]),
        ),
        clips: {'clean-press-male': cleanClip},
        rigs: {'rig-a': (json: rigA.json, bin: rigA.bin)},
        skins: {ExerciseSex.male: fakeSkin},
      );

      final result = await EvalSweep(
        dataSource: ds,
        config: EvalConfig(
          selectionMode: EvalSelectionMode.exercise,
          exerciseIds: const ['clean-press'],
          sexFilter: EvalSexFilter.male,
          renderMode: EvalRenderMode.all,
          outDir: tempOut.path,
        ),
        renderer: smallRenderer,
      ).run();

      expect(result.exitCode, 0);
      expect(result.report.totalClips, 1);
      expect(result.report.passedClips, 1);
      expect(File(result.reportJsonPath).existsSync(), isTrue);
      expect(File(result.reportMarkdownPath).existsSync(), isTrue);
      expect(result.renderedSheets, hasLength(2));

      for (final sheetPath in result.renderedSheets) {
        final bytes = await File(sheetPath).readAsBytes();
        expect(
          bytes.sublist(0, 8),
          equals(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
        );
      }
      expect(
        result.renderedSheets,
        containsAll([
          p.join(tempOut.path, 'sheets', 'clean-press-male-good.png'),
          p.join(tempOut.path, 'sheets', 'clean-press-male-flare.png'),
        ]),
      );
    });

    test(
        'renders only failed mode sheets and records load errors without aborting',
        () async {
      final glitchedClip = _buildModeClip(
        rigHash: rigA.sha256Hex,
        rig: 'rig-a',
        goodStretchX: 0,
        flareStretchX: 8,
      );
      final ds = MemoryExerciseDataSource(
        clips: {'broken-press-male': glitchedClip},
        rigs: {'rig-a': (json: rigA.json, bin: rigA.bin)},
        skins: {ExerciseSex.male: fakeSkin},
      );

      final result = await EvalSweep(
        dataSource: ds,
        config: EvalConfig(
          selectionMode: EvalSelectionMode.exercise,
          exerciseIds: const ['missing-clip', 'broken-press'],
          sexFilter: EvalSexFilter.male,
          outDir: tempOut.path,
        ),
        renderer: smallRenderer,
      ).run();

      expect(result.exitCode, 1);
      expect(result.report.totalClips, 2);
      expect(result.report.loadErrors, 1);
      expect(result.report.errorClips, 1);

      expect(
        result.renderedSheets,
        equals([
          p.join(tempOut.path, 'sheets', 'broken-press-male-flare.png'),
        ]),
      );
      final md = await File(result.reportMarkdownPath).readAsString();
      expect(md, contains('missing-clip'));
      expect(md, contains('broken-press'));
    });

    test('respects --fail-on-warning for warning-only clips', () async {
      // With rest edge (0,2)=1.0 and posed shift +3.0 along X:
      // posedLen = sqrt(3^2 + 1^2) = 3.16x -> warning (>=2.5, <4.0) if maxAbsolute > 2.5.
      final warnClip = _buildModeClip(
        rigHash: rigA.sha256Hex,
        rig: 'rig-a',
        goodStretchX: 3,
      );
      final ds = MemoryExerciseDataSource(
        clips: {'warn-press-male': warnClip},
        rigs: {'rig-a': (json: rigA.json, bin: rigA.bin)},
        skins: {ExerciseSex.male: fakeSkin},
      );

      const validator = AnimationValidator(
        thresholds: ValidationThresholds(
          edgeStretchMaxAbsolute: 5,
          frameJumpWarnMeters: 10,
          frameJumpErrorMeters: 20,
        ),
      );

      final softResult = await EvalSweep(
        dataSource: ds,
        config: EvalConfig(
          selectionMode: EvalSelectionMode.exercise,
          exerciseIds: const ['warn-press'],
          sexFilter: EvalSexFilter.male,
          renderMode: EvalRenderMode.none,
          outDir: tempOut.path,
        ),
        validator: validator,
      ).run();

      expect(softResult.report.warningClips, 1);
      expect(softResult.exitCode, 0);
      expect(softResult.renderedSheets, isEmpty);

      final strictResult = await EvalSweep(
        dataSource: ds,
        config: EvalConfig(
          selectionMode: EvalSelectionMode.exercise,
          exerciseIds: const ['warn-press'],
          sexFilter: EvalSexFilter.male,
          renderMode: EvalRenderMode.none,
          outDir: tempOut.path,
          failOnWarning: true,
        ),
        validator: validator,
      ).run();

      expect(strictResult.exitCode, 1);
    });

    test(
        '--rig-sample deduplicates by ClipHeader.rig before loading full scenes',
        () async {
      final clipA1 = _buildModeClip(
        rigHash: rigA.sha256Hex,
        rig: 'rig-a',
        goodStretchX: 0,
      );
      final clipA2 = _buildModeClip(
        rigHash: rigA.sha256Hex,
        rig: 'rig-a',
        goodStretchX: 0,
      );
      final clipB = _buildModeClip(
        rigHash: rigB.sha256Hex,
        rig: 'rig-b',
        goodStretchX: 0,
        jointCount: 3,
      );

      final ds = _TrackingDataSource(
        catalog: CatalogParser.parseJson(
          jsonEncode([
            {
              'id': 'ex-1',
              'name': 'Ex 1',
              'muscles': const <Object?>[],
              'mistakes': const <Object?>[],
              'frames': 2,
              'fps': 30,
            },
            {
              'id': 'ex-2',
              'name': 'Ex 2',
              'muscles': const <Object?>[],
              'mistakes': const <Object?>[],
              'frames': 2,
              'fps': 30,
            },
            {
              'id': 'ex-3',
              'name': 'Ex 3',
              'muscles': const <Object?>[],
              'mistakes': const <Object?>[],
              'frames': 2,
              'fps': 30,
            },
          ]),
        ),
        clips: {
          'ex-1-male': clipA1,
          'ex-2-male': clipA2,
          'ex-3-male': clipB,
        },
        rigs: {
          'rig-a': (json: rigA.json, bin: rigA.bin),
          'rig-b': (json: rigB.json, bin: rigB.bin),
        },
        skins: {ExerciseSex.male: fakeSkin},
      );

      final result = await EvalSweep(
        dataSource: ds,
        config: EvalConfig(
          selectionMode: EvalSelectionMode.rigSample,
          sexFilter: EvalSexFilter.male,
          renderMode: EvalRenderMode.none,
          outDir: tempOut.path,
        ),
      ).run();

      expect(result.exitCode, 0);
      expect(result.report.totalClips, 2);
      expect(
        result.report.results.map((r) => r.exerciseId),
        unorderedEquals(['ex-1', 'ex-3']),
      );
      expect(ds.loadedRigs, equals(['rig-a', 'rig-b']));
    });

    test('--rig-sample retries rig on later clip after scene load failure',
        () async {
      final clipA = _buildModeClip(
        rigHash: rigA.sha256Hex,
        rig: 'rig-a',
        goodStretchX: 0,
      );
      final ds = _TrackingDataSource(
        failRigOnce: 'rig-a',
        catalog: CatalogParser.parseJson(
          jsonEncode([
            {
              'id': 'ex-1',
              'name': 'Ex 1',
              'muscles': const <Object?>[],
              'mistakes': const <Object?>[],
              'frames': 2,
              'fps': 30,
            },
            {
              'id': 'ex-2',
              'name': 'Ex 2',
              'muscles': const <Object?>[],
              'mistakes': const <Object?>[],
              'frames': 2,
              'fps': 30,
            },
          ]),
        ),
        clips: {'ex-1-male': clipA, 'ex-2-male': clipA},
        rigs: {'rig-a': (json: rigA.json, bin: rigA.bin)},
        skins: {ExerciseSex.male: fakeSkin},
      );

      final result = await EvalSweep(
        dataSource: ds,
        config: EvalConfig(
          selectionMode: EvalSelectionMode.rigSample,
          sexFilter: EvalSexFilter.male,
          renderMode: EvalRenderMode.none,
          outDir: tempOut.path,
        ),
      ).run();

      expect(result.report.loadErrors, 1);
      expect(result.report.passedClips, 1);
      expect(ds.loadedRigs, equals(['rig-a', 'rig-a']));
    });
  });
}
