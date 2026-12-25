import 'dart:async';
import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
// Keep test compatible with both Flutter 3.27+ and 3.50+.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Import example thumbnail implementation directly to test cache & widget.
// ignore: avoid_relative_lib_imports
import '../../example/lib/src/exercise_thumbnail.dart';
import '../test_helpers.dart';

class _CountingDataSource extends MemoryExerciseDataSource {
  _CountingDataSource({
    required super.catalog,
    required super.clips,
    required super.rigs,
    required super.equipment,
    required super.skins,
    this.onLoadScene,
  });

  final Future<ExerciseSceneAssets> Function(
    String exerciseId,
    ExerciseSex sex,
    Future<ExerciseSceneAssets> Function() proceed,
  )? onLoadScene;

  int loadSceneCalls = 0;

  @override
  Future<ExerciseSceneAssets> loadScene(String exerciseId, ExerciseSex sex) {
    loadSceneCalls++;
    Future<ExerciseSceneAssets> proceed() => super.loadScene(exerciseId, sex);
    final hook = onLoadScene;
    if (hook != null) {
      return hook(exerciseId, sex, proceed);
    }
    return proceed();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final synRig = buildSyntheticRig();
  final synEq = buildSyntheticEquipment();
  final synClip = buildSyntheticClip(
    rigHash: synRig.sha256Hex,
    prop: 'bar-heavy',
  );

  Exercise makeExercise(String id, String name) {
    return Exercise.fromJson({
      'id': id,
      'name': name,
      'muscles': const [
        {'name': 'Chest', 'share': 1.0},
      ],
      'mistakes': const <Map<String, Object?>>[],
      'frames': 2,
      'fps': 30,
    });
  }

  _CountingDataSource buildSource(
    List<Exercise> catalog, {
    Future<ExerciseSceneAssets> Function(
      String exerciseId,
      ExerciseSex sex,
      Future<ExerciseSceneAssets> Function() proceed,
    )? onLoadScene,
  }) {
    return _CountingDataSource(
      catalog: catalog,
      clips: {
        for (final ex in catalog) ...{
          '${ex.id}-male': synClip,
          '${ex.id}-female': synClip,
        },
      },
      rigs: {'body-grip-male': (json: synRig.json, bin: synRig.bin)},
      equipment: {'bar-heavy': synEq},
      skins: {
        ExerciseSex.male: Uint8List(0),
        ExerciseSex.female: Uint8List(0),
      },
      onLoadScene: onLoadScene,
    );
  }

  group('ExerciseThumbnailCache', () {
    test('caches rendered PNG and serves hits without re-rendering', () async {
      final ex = makeExercise('bench-press', 'Bench Press');
      final ds = buildSource([ex]);
      final cache = ExerciseThumbnailCache(dataSource: ds);
      addTearDown(cache.dispose);

      expect(
        cache.getCached(
          exerciseId: ex.id,
          sex: ExerciseSex.male,
          theme: ExerciseTheme.softBlue,
          pixelWidth: 48,
          pixelHeight: 48,
        ),
        isNull,
      );

      final first = await cache.load(
        exercise: ex,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 48,
        pixelHeight: 48,
      );
      expect(first, isNotEmpty);
      expect(ds.loadSceneCalls, 1);

      final syncHit = cache.getCached(
        exerciseId: ex.id,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 48,
        pixelHeight: 48,
      );
      expect(syncHit, equals(first));

      final second = await cache.load(
        exercise: ex,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 48,
        pixelHeight: 48,
      );
      expect(second, equals(first));
      expect(ds.loadSceneCalls, 1);
    });

    test('evicts least-recently-used entry at capacity', () async {
      final exA = makeExercise('ex-a', 'Exercise A');
      final exB = makeExercise('ex-b', 'Exercise B');
      final exC = makeExercise('ex-c', 'Exercise C');
      final ds = buildSource([exA, exB, exC]);
      final cache = ExerciseThumbnailCache(dataSource: ds, capacity: 2);
      addTearDown(cache.dispose);

      await cache.load(
        exercise: exA,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 48,
        pixelHeight: 48,
      );
      await cache.load(
        exercise: exB,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 48,
        pixelHeight: 48,
      );
      expect(cache.length, 2);

      // Touch exA via getCached so exB becomes least-recently-used.
      expect(
        cache.getCached(
          exerciseId: exA.id,
          sex: ExerciseSex.male,
          theme: ExerciseTheme.softBlue,
          pixelWidth: 48,
          pixelHeight: 48,
        ),
        isNotNull,
      );

      // Loading exC should evict exB while keeping exA.
      await cache.load(
        exercise: exC,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 48,
        pixelHeight: 48,
      );
      expect(cache.length, 2);
      expect(
        cache.getCached(
          exerciseId: exA.id,
          sex: ExerciseSex.male,
          theme: ExerciseTheme.softBlue,
          pixelWidth: 48,
          pixelHeight: 48,
        ),
        isNotNull,
      );
      expect(
        cache.getCached(
          exerciseId: exB.id,
          sex: ExerciseSex.male,
          theme: ExerciseTheme.softBlue,
          pixelWidth: 48,
          pixelHeight: 48,
        ),
        isNull,
      );
      expect(
        cache.getCached(
          exerciseId: exC.id,
          sex: ExerciseSex.male,
          theme: ExerciseTheme.softBlue,
          pixelWidth: 48,
          pixelHeight: 48,
        ),
        isNotNull,
      );
    });

    test('keys distinctly by sex, theme, and pixel dimensions', () async {
      final ex = makeExercise('bench-press', 'Bench Press');
      final ds = buildSource([ex]);
      final cache = ExerciseThumbnailCache(dataSource: ds);
      addTearDown(cache.dispose);

      await cache.load(
        exercise: ex,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 48,
        pixelHeight: 48,
      );
      await cache.load(
        exercise: ex,
        sex: ExerciseSex.female,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 48,
        pixelHeight: 48,
      );
      await cache.load(
        exercise: ex,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.slateDark,
        pixelWidth: 48,
        pixelHeight: 48,
      );
      await cache.load(
        exercise: ex,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 96,
        pixelHeight: 96,
      );

      expect(ds.loadSceneCalls, 4);
      expect(cache.length, 4);
    });

    test('deduplicates concurrent loads and aborts safely on dispose',
        () async {
      final ex = makeExercise('bench-press', 'Bench Press');
      final loadStarted = Completer<void>();
      final gate = Completer<void>();
      final loadDone = Completer<void>();
      final ds = buildSource(
        [ex],
        onLoadScene: (_, __, proceed) async {
          loadStarted.complete();
          await gate.future;
          try {
            return await proceed();
          } finally {
            loadDone.complete();
          }
        },
      );
      final cache = ExerciseThumbnailCache(dataSource: ds);

      final future1 = cache.load(
        exercise: ex,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 48,
        pixelHeight: 48,
      );
      final future2 = cache.load(
        exercise: ex,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 48,
        pixelHeight: 48,
      );
      expect(identical(future1, future2), isTrue);

      // Wait until loadScene is actively in-flight before disposing.
      await loadStarted.future;
      cache.dispose();
      expect(cache.isDisposed, isTrue);
      expect(cache.length, 0);

      await expectLater(future1, throwsStateError);
      gate.complete();
      await loadDone.future;
      await pumpEventQueue();

      expect(cache.length, 0);
      expect(
        cache.getCached(
          exerciseId: ex.id,
          sex: ExerciseSex.male,
          theme: ExerciseTheme.softBlue,
          pixelWidth: 48,
          pixelHeight: 48,
        ),
        isNull,
      );
      await expectLater(
        cache.load(
          exercise: ex,
          sex: ExerciseSex.male,
          theme: ExerciseTheme.softBlue,
          pixelWidth: 48,
          pixelHeight: 48,
        ),
        throwsStateError,
      );
    });
  });

  Future<void> waitForCached(
    WidgetTester tester,
    ExerciseThumbnailCache cache, {
    required String exerciseId,
    required ExerciseSex sex,
    required ExerciseTheme theme,
    required int pixelWidth,
    required int pixelHeight,
  }) async {
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (cache.getCached(
              exerciseId: exerciseId,
              sex: sex,
              theme: theme,
              pixelWidth: pixelWidth,
              pixelHeight: pixelHeight,
            ) ==
            null &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pump();
  }

  group('ExerciseThumbnailPreview', () {
    testWidgets(
      'shows placeholder while loading, renders Image.memory on success, and wraps in ExcludeSemantics',
      (tester) async {
        final ex = makeExercise('bench-press', 'Bench Press');
        final gate = Completer<void>();
        final ds = buildSource(
          [ex],
          onLoadScene: (_, __, proceed) async {
            await gate.future;
            return proceed();
          },
        );
        final cache = ExerciseThumbnailCache(dataSource: ds);
        addTearDown(cache.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: ExerciseThumbnailPreview(
                  cache: cache,
                  exercise: ex,
                  sex: ExerciseSex.male,
                  theme: ExerciseTheme.softBlue,
                ),
              ),
            ),
          ),
        );

        expect(
          find.descendant(
            of: find.byType(ExerciseThumbnailPreview),
            matching: find.byType(ExcludeSemantics),
          ),
          findsOneWidget,
        );
        expect(find.byType(Image), findsNothing);
        expect(find.byIcon(Icons.fitness_center), findsNothing);

        gate.complete();
        await waitForCached(
          tester,
          cache,
          exerciseId: ex.id,
          sex: ExerciseSex.male,
          theme: ExerciseTheme.softBlue,
          pixelWidth: 144,
          pixelHeight: 144,
        );

        final imageWidget = tester.widget<Image>(find.byType(Image));
        expect(imageWidget.fit, BoxFit.cover);
        expect(imageWidget.gaplessPlayback, isTrue);
      },
    );

    testWidgets('shows fallback icon when thumbnail fails to load', (
      tester,
    ) async {
      final ex = makeExercise('missing-clip', 'Missing Clip');
      final loadDone = Completer<void>();
      final ds = buildSource(
        const [],
        onLoadScene: (_, __, proceed) async {
          try {
            return await proceed();
          } finally {
            if (!loadDone.isCompleted) loadDone.complete();
          }
        },
      );
      final cache = ExerciseThumbnailCache(dataSource: ds);
      addTearDown(cache.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExerciseThumbnailPreview(
              cache: cache,
              exercise: ex,
              sex: ExerciseSex.male,
              theme: ExerciseTheme.softBlue,
            ),
          ),
        ),
      );

      await tester.runAsync(() async {
        await loadDone.future;
        await pumpEventQueue();
      });
      await tester.pump();

      expect(find.byIcon(Icons.fitness_center), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets(
      'refreshes on prop changes and ignores stale async completions',
      (tester) async {
        final exA = makeExercise('ex-a', 'Exercise A');
        final exB = makeExercise('ex-b', 'Exercise B');
        final gateA = Completer<void>();
        final gateB = Completer<void>();
        final ds = buildSource(
          [exA, exB],
          onLoadScene: (exerciseId, _, proceed) async {
            if (exerciseId == 'ex-a') {
              await gateA.future;
            } else if (exerciseId == 'ex-b') {
              await gateB.future;
            }
            return proceed();
          },
        );
        final cache = ExerciseThumbnailCache(dataSource: ds);
        addTearDown(cache.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ExerciseThumbnailPreview(
                cache: cache,
                exercise: exA,
                sex: ExerciseSex.male,
                theme: ExerciseTheme.softBlue,
                size: 48,
              ),
            ),
          ),
        );

        // Update props to exB + slateDark + size 32 before exA finishes.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ExerciseThumbnailPreview(
                cache: cache,
                exercise: exB,
                sex: ExerciseSex.female,
                theme: ExerciseTheme.slateDark,
                size: 32,
              ),
            ),
          ),
        );

        // Complete exA first: stale completion must be ignored (still loading exB).
        gateA.complete();
        await waitForCached(
          tester,
          cache,
          exerciseId: exA.id,
          sex: ExerciseSex.male,
          theme: ExerciseTheme.softBlue,
          pixelWidth: 144,
          pixelHeight: 144,
        );
        expect(find.byType(Image), findsNothing);

        // Complete exB: image renders with exB bytes.
        gateB.complete();
        await waitForCached(
          tester,
          cache,
          exerciseId: exB.id,
          sex: ExerciseSex.female,
          theme: ExerciseTheme.slateDark,
          pixelWidth: 96,
          pixelHeight: 96,
        );

        final image = tester.widget<Image>(find.byType(Image));
        final provider = image.image as MemoryImage;
        final cachedB = cache.getCached(
          exerciseId: exB.id,
          sex: ExerciseSex.female,
          theme: ExerciseTheme.slateDark,
          pixelWidth: 96, // 32 * 3.0 default test DPR clamped to [32, 168]
          pixelHeight: 96,
        );
        expect(cachedB, isNotNull);
        expect(provider.bytes, equals(cachedB));
      },
    );

    testWidgets('handles cache disposal during in-flight load cleanly', (
      tester,
    ) async {
      final ex = makeExercise('ex-a', 'Exercise A');
      final gate = Completer<void>();
      final loadDone = Completer<void>();
      final ds = buildSource(
        [ex],
        onLoadScene: (_, __, proceed) async {
          await gate.future;
          try {
            return await proceed();
          } finally {
            loadDone.complete();
          }
        },
      );
      final cache = ExerciseThumbnailCache(dataSource: ds);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExerciseThumbnailPreview(
              cache: cache,
              exercise: ex,
              sex: ExerciseSex.male,
              theme: ExerciseTheme.softBlue,
            ),
          ),
        ),
      );

      // Dispose cache while widget is still mounted and request is in-flight.
      cache.dispose();
      await tester.pump();
      expect(find.byIcon(Icons.fitness_center), findsOneWidget);

      gate.complete();
      await tester.runAsync(() async {
        await loadDone.future;
        await pumpEventQueue();
      });
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('ignores completion when unmounted during in-flight load', (
      tester,
    ) async {
      final ex = makeExercise('ex-a', 'Exercise A');
      final gate = Completer<void>();
      final ds = buildSource(
        [ex],
        onLoadScene: (_, __, proceed) async {
          await gate.future;
          return proceed();
        },
      );
      final cache = ExerciseThumbnailCache(dataSource: ds);
      addTearDown(cache.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExerciseThumbnailPreview(
              cache: cache,
              exercise: ex,
              sex: ExerciseSex.male,
              theme: ExerciseTheme.softBlue,
            ),
          ),
        ),
      );

      // Unmount preview before load finishes.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      gate.complete();
      await waitForCached(
        tester,
        cache,
        exerciseId: ex.id,
        sex: ExerciseSex.male,
        theme: ExerciseTheme.softBlue,
        pixelWidth: 144,
        pixelHeight: 144,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
