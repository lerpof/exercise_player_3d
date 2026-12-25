import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/rendering/skin_image_cache.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers.dart';
import 'rendering_test_helpers.dart';

const List<int> _pngMagic = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
];

Future<({int width, int height, Uint8List rgba})> _decodePngRgba(
  Uint8List pngBytes,
) async {
  final codec = await ui.instantiateImageCodec(pngBytes);
  try {
    final frameInfo = await codec.getNextFrame();
    final image = frameInfo.image;
    try {
      final byteData = await image.toByteData();
      expect(byteData, isNotNull);
      final rgba = byteData!.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      return (width: image.width, height: image.height, rgba: rgba);
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

int _countDiffPixels(Uint8List a, Uint8List b) {
  expect(a.length, equals(b.length));
  var diffs = 0;
  for (var i = 0; i < a.length; i += 4) {
    if (a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2]) {
      diffs++;
    }
  }
  return diffs;
}

({
  Uint8List clipBytes,
  String rigJson,
  Uint8List rigBin,
  ({String json, Uint8List bin}) eq,
}) _buildTwoMuscleRigAndClip({
  bool zeroFrames = false,
}) {
  // 4 drawn vertices, 2 triangles, 2 muscle groups (group 1 = tri 0, group 2 = tri 1).
  final weld = Uint16List.fromList([0, 1, 2, 3]);
  final uv = Uint16List.fromList([
    0, 0, //
    65535, 0, //
    32768, 65535, //
    65535, 65535, //
  ]);
  final indices = Uint16List.fromList([
    0, 1, 2, //
    1, 3, 2, //
  ]);
  final spans = Uint8List.fromList([1, 1, 1, 1]);
  final bones = Uint8List.fromList([0, 0, 1, 1]);
  final bind = Float32List.fromList([
    -0.5, 0.2, 0.0, 1.0, //
    0.5, 0.2, 0.0, 1.0, //
    -0.2, 1.4, 0.0, 1.0, //
    0.6, 1.4, 0.0, 1.0, //
  ]);

  final rigBuilder = BytesBuilder();
  final rigLayout = <String, List<int>>{};
  void addRig(String name, TypedData data, {int align = 4}) {
    final rem = rigBuilder.length % align;
    if (rem != 0) rigBuilder.add(Uint8List(align - rem));
    final off = rigBuilder.length;
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    rigBuilder.add(bytes);
    rigLayout[name] = [off, bytes.length];
  }

  addRig('weld', weld, align: 2);
  addRig('uv', uv, align: 2);
  addRig('indices', indices, align: 2);
  addRig('spans', spans, align: 1);
  addRig('bones', bones, align: 1);
  addRig('bind', bind);

  final rigBin = rigBuilder.toBytes();
  final rigHash = RigParser.computeSha256(rigBin);
  final rigJson = jsonEncode({
    'layout': rigLayout,
    'joints': ['pelvis', 'upperL'],
    'counts': [6],
    'colors': [0xBDC6C7],
  });

  final depth =
      zeroFrames ? Float32List(0) : Float32List.fromList([0.0, 0.5, 1.0]);
  final good = Float32List(2 * 2 * 12);
  for (var pose = 0; pose < 2; pose++) {
    for (var j = 0; j < 2; j++) {
      final base = (pose * 2 + j) * 12;
      good[base + 0] = 1;
      good[base + 5] = 1;
      good[base + 10] = 1;
      good[base + 7] = pose * 0.4;
    }
  }
  final faces = Uint16List.fromList([0, 1]);

  final clipBuilder = BytesBuilder();
  final clipLayout = <String, List<int>>{};
  void addClip(String name, TypedData data, {int align = 4}) {
    final rem = clipBuilder.length % align;
    if (rem != 0) clipBuilder.add(Uint8List(align - rem));
    final off = clipBuilder.length;
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    clipBuilder.add(bytes);
    clipLayout[name] = [off, bytes.length];
  }

  addClip('depth', depth);
  addClip('good', good);
  addClip('faces', faces, align: 2);

  final clipBytes = buildSyntheticTtf1(
    header: <String, Object?>{
      'rig': 'body-grip-male',
      'rigHash': rigHash,
      'fps': 30,
      'steps': [
        [0],
      ],
      'paths': {'good': 'good'},
      // base=0, muscle1=3 indices, muscle2=3 indices
      'counts': [0, 3, 3],
      'colors': [0xBDC6C7, 0xFF5A4E, 0xFF5A4E],
      'camera': {
        'center': [0.0, 0.8, 0.0],
        'from': [0.0, 0.2, 1.0],
        'height': 2.0,
        'width': 2.0,
      },
      'bounds': [
        [-1.0, 0.0, -1.0],
        [1.0, 2.0, 1.0],
      ],
      'shadows': [
        [0.0, 0.0, 0.2, 0.1],
      ],
      'stationary': 'bench',
      'layout': clipLayout,
    },
    payload: clipBuilder.toBytes(),
  );

  return (
    clipBytes: clipBytes,
    rigJson: rigJson,
    rigBin: rigBin,
    eq: buildSyntheticEquipment(),
  );
}

MemoryExerciseDataSource _buildMemoryDataSource({
  Uint8List? skinBytes,
  bool zeroFrames = false,
  String exerciseId = 'bench-press',
}) {
  final scene = _buildTwoMuscleRigAndClip(zeroFrames: zeroFrames);
  return MemoryExerciseDataSource(
    clips: <String, Uint8List>{
      '$exerciseId-male': scene.clipBytes,
      '$exerciseId-female': scene.clipBytes,
    },
    rigs: <String, ({String json, Uint8List bin})>{
      'body-grip-male': (json: scene.rigJson, bin: scene.rigBin),
    },
    equipment: <String, ({String json, Uint8List bin})>{
      'bench': scene.eq,
    },
    skins: <ExerciseSex, Uint8List>{
      ExerciseSex.male: skinBytes ?? Uint8List(0),
      ExerciseSex.female: skinBytes ?? Uint8List(0),
    },
  );
}

class _SpyDataSource extends ExerciseDataSource {
  _SpyDataSource(this._inner, {this.onLoadScene});

  final ExerciseDataSource _inner;
  final Future<ExerciseSceneAssets> Function(
    String exerciseId,
    ExerciseSex sex,
    Future<ExerciseSceneAssets> Function() proceed,
  )? onLoadScene;

  int loadSceneCalls = 0;

  @override
  Future<List<Exercise>> loadCatalog() => _inner.loadCatalog();

  @override
  Future<ExerciseClip> loadClip(String exerciseId, ExerciseSex sex) =>
      _inner.loadClip(exerciseId, sex);

  @override
  Future<ExerciseRig> loadRig(String rigName, {String? expectedSha256}) =>
      _inner.loadRig(rigName, expectedSha256: expectedSha256);

  @override
  Future<ExerciseEquipment> loadEquipment(String name) =>
      _inner.loadEquipment(name);

  @override
  Future<Uint8List> loadSkin(ExerciseSex sex) => _inner.loadSkin(sex);

  @override
  Future<ExerciseSceneAssets> loadScene(String exerciseId, ExerciseSex sex) {
    loadSceneCalls++;
    Future<ExerciseSceneAssets> proceed() => _inner.loadScene(exerciseId, sex);
    final hook = onLoadScene;
    if (hook != null) {
      return hook(exerciseId, sex, proceed);
    }
    return proceed();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(SkinImageCache.shared.clear);
  tearDown(SkinImageCache.shared.clear);

  group('ExerciseThumbnailRenderer', () {
    test(
      'renders valid PNG with default and rounded fractional dimensions',
      () async {
        final ds = _buildMemoryDataSource();
        final renderer = ExerciseThumbnailRenderer(dataSource: ds);
        addTearDown(renderer.dispose);

        final defaultPng = await renderer.renderThumbnail(
          exerciseId: 'bench-press',
        );
        expect(defaultPng.length, greaterThan(8));
        expect(defaultPng.sublist(0, 8), equals(_pngMagic));
        final decodedDefault = await _decodePngRgba(defaultPng);
        expect(decodedDefault.width, equals(168));
        expect(decodedDefault.height, equals(168));

        final roundedPng = await renderer.renderThumbnail(
          exerciseId: 'bench-press',
          size: const Size(100.6, 80.4),
        );
        expect(roundedPng.sublist(0, 8), equals(_pngMagic));
        final decodedRounded = await _decodePngRgba(roundedPng);
        expect(decodedRounded.width, equals(101));
        expect(decodedRounded.height, equals(80));

        final clampedSmallPng = await renderer.renderThumbnail(
          exerciseId: 'bench-press',
          size: const Size(0.2, 0.2),
        );
        final decodedSmall = await _decodePngRgba(clampedSmallPng);
        expect(decodedSmall.width, equals(1));
        expect(decodedSmall.height, equals(1));
      },
    );

    test(
      'light (softBlue / studioLight) vs dark (slateDark) themes produce distinct backdrop pixels',
      () async {
        final ds = _buildMemoryDataSource();
        final renderer = ExerciseThumbnailRenderer(dataSource: ds);
        addTearDown(renderer.dispose);

        final softBlue = await _decodePngRgba(
          await renderer.renderThumbnail(
            exerciseId: 'bench-press',
            size: const Size.square(64),
          ),
        );
        final studioLight = await _decodePngRgba(
          await renderer.renderThumbnail(
            exerciseId: 'bench-press',
            size: const Size.square(64),
            theme: ExerciseTheme.studioLight,
          ),
        );
        final slateDark = await _decodePngRgba(
          await renderer.renderThumbnail(
            exerciseId: 'bench-press',
            size: const Size.square(64),
            theme: ExerciseTheme.slateDark,
          ),
        );

        // Top-left corner pixel (0, 0) reflects the theme backdrop.
        final softBlueLuminance =
            softBlue.rgba[0] + softBlue.rgba[1] + softBlue.rgba[2];
        final studioLuminance =
            studioLight.rgba[0] + studioLight.rgba[1] + studioLight.rgba[2];
        final darkLuminance =
            slateDark.rgba[0] + slateDark.rgba[1] + slateDark.rgba[2];

        expect(softBlueLuminance, greaterThan(darkLuminance + 200));
        expect(studioLuminance, greaterThan(darkLuminance + 200));
        expect(
          _countDiffPixels(softBlue.rgba, slateDark.rgba),
          greaterThan(1000),
        );
      },
    );

    test(
      'exercise muscle shares, muscle isolation, and accent color change rendered output',
      () async {
        final ds = _buildMemoryDataSource();
        final renderer = ExerciseThumbnailRenderer(dataSource: ds);
        addTearDown(renderer.dispose);

        const fullShares = Exercise(
          id: 'bench-press',
          name: 'Bench Press',
          muscles: <ExerciseMuscle>[
            ExerciseMuscle(name: 'Chest', share: 1),
            ExerciseMuscle(name: 'Triceps', share: 1),
          ],
          mistakes: <ExerciseMistake>[],
          frames: 3,
          fps: 30,
        );
        const partialShares = Exercise(
          id: 'bench-press',
          name: 'Bench Press',
          muscles: <ExerciseMuscle>[
            ExerciseMuscle(name: 'Chest', share: 0.2),
            ExerciseMuscle(name: 'Triceps', share: 0.1),
          ],
          mistakes: <ExerciseMistake>[],
          frames: 3,
          fps: 30,
        );

        final baseRgba = (await _decodePngRgba(
          await renderer.renderThumbnail(
            exercise: fullShares,
            size: const Size.square(96),
          ),
        ))
            .rgba;

        final partialRgba = (await _decodePngRgba(
          await renderer.renderThumbnail(
            exercise: partialShares,
            size: const Size.square(96),
          ),
        ))
            .rgba;
        expect(_countDiffPixels(baseRgba, partialRgba), greaterThan(10));

        final isolatedRgba = (await _decodePngRgba(
          await renderer.renderThumbnail(
            exercise: fullShares,
            size: const Size.square(96),
            muscle: 1,
          ),
        ))
            .rgba;
        expect(_countDiffPixels(baseRgba, isolatedRgba), greaterThan(10));

        final blueAccentRgba = (await _decodePngRgba(
          await renderer.renderThumbnail(
            exercise: fullShares,
            size: const Size.square(96),
            accent: const Color(0xFF007AFF),
          ),
        ))
            .rgba;
        expect(_countDiffPixels(baseRgba, blueAccentRgba), greaterThan(10));
      },
    );

    test(
      'clamps negative and out-of-range frames and throws ExerciseDataException on 0-frame clip',
      () async {
        final ds = _buildMemoryDataSource();
        final renderer = ExerciseThumbnailRenderer(dataSource: ds);
        addTearDown(renderer.dispose);

        final frame0 = await renderer.renderThumbnail(
          exerciseId: 'bench-press',
          size: const Size.square(64),
        );
        final negativeFrame = await renderer.renderThumbnail(
          exerciseId: 'bench-press',
          size: const Size.square(64),
          frame: -10,
        );
        expect(negativeFrame, equals(frame0));

        final lastFrame = await renderer.renderThumbnail(
          exerciseId: 'bench-press',
          size: const Size.square(64),
          frame: 2,
        );
        final overflowFrame = await renderer.renderThumbnail(
          exerciseId: 'bench-press',
          size: const Size.square(64),
          frame: 999,
        );
        expect(overflowFrame, equals(lastFrame));
        expect(lastFrame, isNot(equals(frame0)));

        final zeroDs = _buildMemoryDataSource(zeroFrames: true);
        final zeroRenderer = ExerciseThumbnailRenderer(dataSource: zeroDs);
        addTearDown(zeroRenderer.dispose);

        await expectLater(
          zeroRenderer.renderThumbnail(exerciseId: 'bench-press'),
          throwsA(isA<ExerciseDataException>()),
        );
      },
    );

    test(
      'deduplicates concurrent identical calls and distinguishes differing muscle shares',
      () async {
        final gate = Completer<void>();
        final spy = _SpyDataSource(
          _buildMemoryDataSource(),
          onLoadScene: (_, __, proceed) async {
            await gate.future;
            return proceed();
          },
        );
        final renderer = ExerciseThumbnailRenderer(dataSource: spy);
        addTearDown(renderer.dispose);

        const exerciseA = Exercise(
          id: 'bench-press',
          name: 'Bench Press',
          muscles: <ExerciseMuscle>[
            ExerciseMuscle(name: 'Chest', share: 1),
            ExerciseMuscle(name: 'Triceps', share: 0.8),
          ],
          mistakes: <ExerciseMistake>[],
          frames: 3,
          fps: 30,
        );
        const exerciseB = Exercise(
          id: 'bench-press',
          name: 'Bench Press',
          muscles: <ExerciseMuscle>[
            ExerciseMuscle(name: 'Chest', share: 0.1),
            ExerciseMuscle(name: 'Triceps', share: 0.1),
          ],
          mistakes: <ExerciseMistake>[],
          frames: 3,
          fps: 30,
        );

        final f1 = renderer.renderThumbnail(
          exercise: exerciseA,
          size: const Size.square(64),
        );
        final f2 = renderer.renderThumbnail(
          exercise: exerciseA,
          size: const Size.square(64),
        );
        final f3 = renderer.renderThumbnail(
          exercise: exerciseB,
          size: const Size.square(64),
        );

        gate.complete();
        final results = await Future.wait<Uint8List>(<Future<Uint8List>>[
          f1,
          f2,
          f3,
        ]);

        // f1 + f2 share 1 loadScene call; f3 has different muscle shares -> 2nd call.
        expect(spy.loadSceneCalls, equals(2));
        expect(results[0], equals(results[1]));
        expect(results[0], isNot(equals(results[2])));
      },
    );

    test(
      'bounds concurrent loadScene executions to maxConcurrent in FIFO order',
      () async {
        final startedOrder = <String>[];
        final gates = <String, Completer<void>>{
          'ex-1': Completer<void>(),
          'ex-2': Completer<void>(),
          'ex-3': Completer<void>(),
        };
        var active = 0;
        var maxObserved = 0;

        final scene = _buildTwoMuscleRigAndClip();
        final baseDs = MemoryExerciseDataSource(
          clips: <String, Uint8List>{
            'ex-1-male': scene.clipBytes,
            'ex-2-male': scene.clipBytes,
            'ex-3-male': scene.clipBytes,
          },
          rigs: <String, ({String json, Uint8List bin})>{
            'body-grip-male': (json: scene.rigJson, bin: scene.rigBin),
          },
          equipment: <String, ({String json, Uint8List bin})>{
            'bench': scene.eq,
          },
          skins: <ExerciseSex, Uint8List>{ExerciseSex.male: Uint8List(0)},
        );

        final spy = _SpyDataSource(
          baseDs,
          onLoadScene: (id, _, proceed) async {
            startedOrder.add(id);
            active++;
            if (active > maxObserved) maxObserved = active;
            try {
              await gates[id]!.future;
              return await proceed();
            } finally {
              active--;
            }
          },
        );

        final renderer = ExerciseThumbnailRenderer(
          dataSource: spy,
          maxConcurrent: 1,
        );
        addTearDown(renderer.dispose);

        final f1 = renderer.renderThumbnail(
          exerciseId: 'ex-1',
          size: const Size.square(32),
        );
        final f2 = renderer.renderThumbnail(
          exerciseId: 'ex-2',
          size: const Size.square(32),
        );
        final f3 = renderer.renderThumbnail(
          exerciseId: 'ex-3',
          size: const Size.square(32),
        );

        await Future<void>.delayed(Duration.zero);
        expect(startedOrder, equals(<String>['ex-1']));
        expect(maxObserved, equals(1));

        gates['ex-1']!.complete();
        await f1;
        await Future<void>.delayed(Duration.zero);
        expect(startedOrder, equals(<String>['ex-1', 'ex-2']));
        expect(maxObserved, equals(1));

        gates['ex-2']!.complete();
        await f2;
        await Future<void>.delayed(Duration.zero);
        expect(startedOrder, equals(<String>['ex-1', 'ex-2', 'ex-3']));
        expect(maxObserved, equals(1));

        gates['ex-3']!.complete();
        await f3;
        expect(maxObserved, equals(1));
      },
    );

    test('validates constructor and renderThumbnail arguments at runtime',
        () async {
      final ds = _buildMemoryDataSource();

      expect(
        () => ExerciseThumbnailRenderer(dataSource: ds, maxConcurrent: 0),
        throwsArgumentError,
      );
      expect(
        () => ExerciseThumbnailRenderer(dataSource: ds, maxConcurrent: -2),
        throwsArgumentError,
      );

      final renderer = ExerciseThumbnailRenderer(dataSource: ds);
      addTearDown(renderer.dispose);

      await expectLater(
        renderer.renderThumbnail(),
        throwsArgumentError,
      );
      await expectLater(
        renderer.renderThumbnail(exerciseId: ''),
        throwsArgumentError,
      );
      await expectLater(
        renderer.renderThumbnail(
          exercise: const Exercise(
            id: '',
            name: 'Empty',
            muscles: <ExerciseMuscle>[],
            mistakes: <ExerciseMistake>[],
            frames: 1,
            fps: 30,
          ),
        ),
        throwsArgumentError,
      );

      for (final badSize in <Size>[
        Size.zero,
        const Size(-10, 100),
        const Size(100, -10),
        const Size(double.nan, 100),
        const Size(100, double.infinity),
      ]) {
        await expectLater(
          renderer.renderThumbnail(exerciseId: 'bench-press', size: badSize),
          throwsArgumentError,
        );
      }
    });

    test(
      'propagates missing/corrupt clip errors, allows retry, and handles corrupt skinBytes gracefully',
      () async {
        final scene = _buildTwoMuscleRigAndClip();
        var shouldFail = true;
        final baseDs = MemoryExerciseDataSource(
          clips: <String, Uint8List>{
            'bench-press-male': scene.clipBytes,
            'corrupt-clip-male': Uint8List.fromList(<int>[1, 2, 3, 4]),
          },
          rigs: <String, ({String json, Uint8List bin})>{
            'body-grip-male': (json: scene.rigJson, bin: scene.rigBin),
          },
          equipment: <String, ({String json, Uint8List bin})>{
            'bench': scene.eq,
          },
          skins: <ExerciseSex, Uint8List>{
            // Corrupt non-empty skin bytes should degrade gracefully.
            ExerciseSex.male: Uint8List.fromList(<int>[0xDE, 0xAD, 0xBE, 0xEF]),
          },
        );
        final flakySpy = _SpyDataSource(
          baseDs,
          onLoadScene: (id, sex, proceed) async {
            if (id == 'bench-press' && shouldFail) {
              throw const ExerciseDataException('Transient network error');
            }
            return proceed();
          },
        );

        final renderer = ExerciseThumbnailRenderer(dataSource: flakySpy);
        addTearDown(renderer.dispose);

        await expectLater(
          renderer.renderThumbnail(exerciseId: 'missing-exercise'),
          throwsA(isA<ExerciseDataException>()),
        );
        await expectLater(
          renderer.renderThumbnail(exerciseId: 'corrupt-clip'),
          throwsA(isA<Ttf1FormatException>()),
        );

        // Transient failure clears _inFlight so subsequent retry succeeds even
        // when skinBytes are corrupt.
        await expectLater(
          renderer.renderThumbnail(exerciseId: 'bench-press'),
          throwsA(isA<ExerciseDataException>()),
        );
        shouldFail = false;
        final png = await renderer.renderThumbnail(
          exerciseId: 'bench-press',
          size: const Size.square(48),
        );
        expect(png.sublist(0, 8), equals(_pngMagic));
      },
    );

    test(
      'dispose() is idempotent, rejects subsequent calls, and fails queued/in-flight calls fast with StateError',
      () async {
        final gate = Completer<void>();
        final spy = _SpyDataSource(
          _buildMemoryDataSource(),
          onLoadScene: (_, __, proceed) async {
            await gate.future;
            return proceed();
          },
        );
        final renderer = ExerciseThumbnailRenderer(
          dataSource: spy,
          maxConcurrent: 1,
        );

        final inFlight = renderer.renderThumbnail(
          exerciseId: 'bench-press',
          size: const Size.square(48),
        );
        final queued = renderer.renderThumbnail(
          exerciseId: 'bench-press',
          size: const Size.square(64),
        );

        await Future<void>.delayed(Duration.zero);
        renderer
          ..dispose()
          ..dispose(); // double dispose is safe

        await expectLater(inFlight, throwsStateError);
        await expectLater(queued, throwsStateError);
        await expectLater(
          renderer.renderThumbnail(exerciseId: 'bench-press'),
          throwsStateError,
        );

        // Completing underlying loadScene after dispose cleans up cleanly.
        gate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      },
    );

    test(
      'bounds skin clone cache and handles >4 distinct skins concurrently and sequentially',
      () async {
        final skins = <String, Uint8List>{
          'skin-0': await buildSolidPng(0xFF202020),
          'skin-1': await buildSolidPng(0xFF404040),
          'skin-2': await buildSolidPng(0xFF606060),
          'skin-3': await buildSolidPng(0xFF808080),
          'skin-4': await buildSolidPng(0xFFA0A0A0),
          'skin-5': await buildSolidPng(0xFFC0C0C0),
        };
        final scene = _buildTwoMuscleRigAndClip();
        final baseDs = MemoryExerciseDataSource(
          clips: <String, Uint8List>{
            for (final id in skins.keys) '$id-male': scene.clipBytes,
          },
          rigs: <String, ({String json, Uint8List bin})>{
            'body-grip-male': (json: scene.rigJson, bin: scene.rigBin),
          },
          equipment: <String, ({String json, Uint8List bin})>{
            'bench': scene.eq,
          },
          skins: <ExerciseSex, Uint8List>{ExerciseSex.male: Uint8List(0)},
        );
        final skinDs = _SpyDataSource(
          baseDs,
          onLoadScene: (id, _, proceed) async {
            final assets = await proceed();
            return ExerciseSceneAssets(
              clip: assets.clip,
              rig: assets.rig,
              equipment: assets.equipment,
              skinBytes: skins[id]!,
            );
          },
        );
        final renderer = ExerciseThumbnailRenderer(
          dataSource: skinDs,
        );
        addTearDown(renderer.dispose);

        final concurrentPngs = await Future.wait<Uint8List>(<Future<Uint8List>>[
          for (final id in skins.keys)
            renderer.renderThumbnail(
              exerciseId: id,
              size: const Size.square(48),
            ),
        ]);
        for (final png in concurrentPngs) {
          expect(png.sublist(0, 8), equals(_pngMagic));
        }
        expect(
          SkinImageCache.shared.debugCacheLength,
          equals(SkinImageCache.defaultCapacity),
        );
        expect(SkinImageCache.shared.debugDecodeCount, equals(skins.length));

        final reRenderedFirst = await renderer.renderThumbnail(
          exerciseId: 'skin-0',
          size: const Size.square(48),
        );
        expect(reRenderedFirst, equals(concurrentPngs[0]));
        expect(
          SkinImageCache.shared.debugCacheLength,
          equals(SkinImageCache.defaultCapacity),
        );
        expect(
          SkinImageCache.shared.debugDecodeCount,
          equals(skins.length + 1),
        );

        final sequentialLast = await renderer.renderThumbnail(
          exerciseId: 'skin-5',
          size: const Size.square(48),
        );
        expect(sequentialLast, equals(concurrentPngs[5]));
      },
    );

    testWidgets(
      'shares SkinImageCache with ExercisePlayer3D (single decode, dispose isolation)',
      (tester) async {
        final skinBytes = await tester.runAsync(
          () => buildSolidPng(0xFF707070),
        );
        final ds = _buildMemoryDataSource(skinBytes: skinBytes);

        final thumbRenderer = ExerciseThumbnailRenderer(dataSource: ds);
        addTearDown(thumbRenderer.dispose);

        final thumbPng = await tester.runAsync(
          () => thumbRenderer.renderThumbnail(
            exerciseId: 'bench-press',
            size: const Size.square(64),
          ),
        );
        expect(thumbPng!.sublist(0, 8), equals(_pngMagic));
        expect(SkinImageCache.shared.debugDecodeCount, equals(1));
        expect(SkinImageCache.shared.debugCacheLength, equals(1));

        var ready = false;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: 120,
              height: 120,
              child: ExercisePlayer3D(
                dataSource: ds,
                exerciseId: 'bench-press',
                playing: false,
                onReady: (_) => ready = true,
              ),
            ),
          ),
        );

        await tester.runAsync(() async {
          for (var i = 0; i < 20 && !ready; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();

        expect(ready, isTrue);
        expect(SkinImageCache.shared.debugDecodeCount, equals(1));
        expect(SkinImageCache.shared.debugCacheLength, equals(1));

        // Disposing thumbnail renderer does not break mounted ExercisePlayer3D.
        thumbRenderer.dispose();
        await tester.pump();
        expect(find.byType(ExercisePlayer3D), findsOneWidget);
        expect(SkinImageCache.shared.debugDecodeCount, equals(1));
      },
    );
  });
}
