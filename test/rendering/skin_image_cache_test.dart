import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/canvas_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:exercise_player_3d/src/rendering/skin_image_cache.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers.dart';
import 'rendering_test_helpers.dart';

void main() {
  setUp(SkinImageCache.shared.clear);

  tearDown(SkinImageCache.shared.clear);

  group('SkinImageCache', () {
    test('throws ArgumentError when capacity is not positive', () {
      expect(() => SkinImageCache(capacity: 0), throwsArgumentError);
      expect(() => SkinImageCache(capacity: -1), throwsArgumentError);
    });

    test('returns null for empty bytes without decoding or caching', () async {
      final cache = SkinImageCache();
      addTearDown(cache.clear);

      final image = await cache.acquire(Uint8List(0));
      expect(image, isNull);
      expect(cache.debugDecodeCount, 0);
      expect(cache.debugCacheLength, 0);
    });

    test('returns null for invalid bytes without throwing or caching',
        () async {
      final cache = SkinImageCache();
      addTearDown(cache.clear);

      final image = await cache.acquire(
        Uint8List.fromList(<int>[0xDE, 0xAD, 0xBE, 0xEF]),
      );
      expect(image, isNull);
      expect(cache.debugDecodeCount, 1);
      expect(cache.debugCacheLength, 0);
    });

    test(
      'repeated acquire decodes once and returns independent clones',
      () async {
        final cache = SkinImageCache();
        addTearDown(cache.clear);
        final pngBytes = await buildSolidPng(0xFF808080);

        final first = await cache.acquire(pngBytes);
        final second = await cache.acquire(pngBytes);
        addTearDown(() => second?.dispose());

        expect(first, isNotNull);
        expect(second, isNotNull);
        expect(identical(first, second), isFalse);
        expect(cache.debugDecodeCount, 1);
        expect(cache.debugCacheLength, 1);

        first!.dispose();
        expect(second!.debugDisposed, isFalse);
        final bytes = await second.toByteData();
        expect(bytes, isNotNull);
        expect(bytes!.lengthInBytes, 4 * 4 * 4);
      },
    );

    test('concurrent acquires share a single in-flight decode', () async {
      final cache = SkinImageCache();
      addTearDown(cache.clear);
      final pngBytes = await buildSolidPng(0xFFA0A0A0);

      final results = await Future.wait<ui.Image?>(<Future<ui.Image?>>[
        cache.acquire(pngBytes),
        cache.acquire(pngBytes),
        cache.acquire(pngBytes),
      ]);
      addTearDown(() {
        for (final img in results) {
          if (img != null && !img.debugDisposed) {
            img.dispose();
          }
        }
      });

      expect(cache.debugDecodeCount, 1);
      expect(cache.debugCacheLength, 1);
      expect(results, everyElement(isNotNull));
      expect(identical(results[0], results[1]), isFalse);
      expect(identical(results[1], results[2]), isFalse);
      expect(identical(results[0], results[2]), isFalse);

      results[0]!.dispose();
      expect(await results[1]!.toByteData(), isNotNull);
      expect(await results[2]!.toByteData(), isNotNull);
    });

    test('clear() during in-flight decode does not repopulate cache', () async {
      final cache = SkinImageCache();
      addTearDown(cache.clear);
      final pngBytes = await buildSolidPng(0xFF666666);

      final pending = cache.acquire(pngBytes);
      cache.clear();
      final image = await pending;
      addTearDown(() => image?.dispose());

      expect(image, isNotNull);
      expect(image!.debugDisposed, isFalse);
      expect(await image.toByteData(), isNotNull);
      expect(cache.debugCacheLength, 0);
      expect(cache.debugDecodeCount, 0);
    });

    test(
      'LRU eviction caps at 4 entries and preserves live consumer clones',
      () async {
        final cache = SkinImageCache();
        addTearDown(cache.clear);

        final pngA = await buildSolidPng(0xFF101010);
        final pngB = await buildSolidPng(0xFF303030);
        final pngC = await buildSolidPng(0xFF505050);
        final pngD = await buildSolidPng(0xFF707070);
        final pngE = await buildSolidPng(0xFF909090);

        final cloneA = await cache.acquire(pngA);
        final cloneB = await cache.acquire(pngB);
        final cloneC = await cache.acquire(pngC);
        final cloneD = await cache.acquire(pngD);
        addTearDown(() {
          cloneA?.dispose();
          cloneB?.dispose();
          cloneC?.dispose();
          cloneD?.dispose();
        });

        expect(cache.debugCacheLength, 4);
        expect(cache.debugDecodeCount, 4);

        // Touch A so B becomes the least-recently-used entry.
        final cloneA2 = await cache.acquire(pngA);
        addTearDown(() => cloneA2?.dispose());
        expect(cache.debugDecodeCount, 4);

        // Insert E -> evicts B, keeps A/C/D/E.
        final cloneE = await cache.acquire(pngE);
        addTearDown(() => cloneE?.dispose());
        expect(cache.debugCacheLength, 4);
        expect(cache.debugDecodeCount, 5);

        // Live clone of evicted entry B remains readable.
        expect(cloneB!.debugDisposed, isFalse);
        expect(await cloneB.toByteData(), isNotNull);

        // A is still cached (no decode).
        final cloneA3 = await cache.acquire(pngA);
        addTearDown(() => cloneA3?.dispose());
        expect(cache.debugDecodeCount, 5);

        // B was evicted (re-acquiring triggers decode).
        final cloneB2 = await cache.acquire(pngB);
        addTearDown(() => cloneB2?.dispose());
        expect(cache.debugDecodeCount, 6);
      },
    );
  });

  group('CanvasExerciseRenderer shader lifecycle', () {
    test('disposes replaced shader on swap, null image, and dispose()',
        () async {
      final synRig = buildSyntheticRig();
      final synClip = buildSyntheticClip(rigHash: synRig.sha256Hex);
      final clip = Ttf1Parser.parseClip(synClip);
      final rig = RigParser.parse(headerJson: synRig.json, binary: synRig.bin);
      final skin = SkinningEngine(clip: clip, rig: rig)..pose(0);
      final camera = OrbitCamera()
        ..show(clip.header.camera!, clip.header.bounds);

      final imgA = await SkinImageCache.shared.acquire(
        await buildSolidPng(0xFF444444),
      );
      final imgB = await SkinImageCache.shared.acquire(
        await buildSolidPng(0xFF888888),
      );
      addTearDown(() {
        imgA?.dispose();
        imgB?.dispose();
      });

      final renderer = CanvasExerciseRenderer();
      addTearDown(renderer.dispose);

      void renderWith(ui.Image? skinImage) {
        final recorder = ui.PictureRecorder();
        final canvas =
            ui.Canvas(recorder, const ui.Rect.fromLTWH(0, 0, 64, 64));
        renderer.render(
          canvas,
          const Size(64, 64),
          RenderSceneData(
            skin: skin,
            camera: camera,
            equipment: const <RenderEquipmentInstance>[],
            paintWeights: Float32List(skin.spans.length),
            theme: ExerciseTheme.softBlue,
            accent: const Color(0xFFFF5A4E),
            isMistakeHighlight: false,
            skinImage: skinImage,
          ),
        );
        recorder.endRecording().dispose();
      }

      renderWith(imgA);
      final shaderA = renderer.debugCachedShader;
      expect(shaderA, isNotNull);
      expect(shaderA!.debugDisposed, isFalse);

      renderWith(imgB);
      final shaderB = renderer.debugCachedShader;
      expect(shaderB, isNotNull);
      expect(identical(shaderA, shaderB), isFalse);
      expect(shaderA.debugDisposed, isTrue);
      expect(shaderB!.debugDisposed, isFalse);

      renderWith(null);
      expect(shaderB.debugDisposed, isTrue);
      expect(renderer.debugCachedShader, isNull);

      renderWith(imgA);
      final shaderA2 = renderer.debugCachedShader;
      expect(shaderA2, isNotNull);
      expect(shaderA2!.debugDisposed, isFalse);

      renderer.dispose();
      expect(shaderA2.debugDisposed, isTrue);
      expect(renderer.debugCachedShader, isNull);
    });
  });

  group('ExercisePlayer3D shared SkinImageCache', () {
    testWidgets(
      'multiple players sharing identical skinBytes decode once and survive disposing one',
      (tester) async {
        final synRig = buildSyntheticRig();
        final synEq = buildSyntheticEquipment();
        final synClip = buildSyntheticClip(
          rigHash: synRig.sha256Hex,
          prop: 'bar-heavy',
        );
        final skinBytes = await tester.runAsync(
          () => buildSolidPng(0xFF909090),
        );

        final dataSource = MemoryExerciseDataSource(
          clips: <String, Uint8List>{'barbell-bench-press-male': synClip},
          rigs: <String, ({String json, Uint8List bin})>{
            'body-grip-male': (json: synRig.json, bin: synRig.bin),
          },
          equipment: <String, ({String json, Uint8List bin})>{
            'bar-heavy': synEq,
          },
          skins: <ExerciseSex, Uint8List>{ExerciseSex.male: skinBytes!},
        );

        var showFirst = true;
        late StateSetter setHostState;
        var readyCount = 0;

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return Row(
                  children: <Widget>[
                    if (showFirst)
                      SizedBox(
                        width: 150,
                        height: 150,
                        child: ExercisePlayer3D(
                          dataSource: dataSource,
                          exerciseId: 'barbell-bench-press',
                          playing: false,
                          onReady: (_) => readyCount++,
                        ),
                      ),
                    SizedBox(
                      width: 150,
                      height: 150,
                      child: ExercisePlayer3D(
                        dataSource: dataSource,
                        exerciseId: 'barbell-bench-press',
                        playing: false,
                        onReady: (_) => readyCount++,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );

        await tester.runAsync(() async {
          for (var i = 0; i < 20 && readyCount < 2; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();

        expect(readyCount, 2);
        expect(SkinImageCache.shared.debugDecodeCount, 1);
        expect(SkinImageCache.shared.debugCacheLength, 1);

        // Dispose first widget while second remains mounted and repaints.
        setHostState(() => showFirst = false);
        await tester.pumpAndSettle();

        expect(find.byType(ExercisePlayer3D), findsOneWidget);
        expect(SkinImageCache.shared.debugDecodeCount, 1);
        expect(SkinImageCache.shared.debugCacheLength, 1);
      },
    );
  });
}
