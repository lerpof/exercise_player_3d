import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
// Keep test compatible with both Flutter 3.27+ and 3.50+.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Import the example app entrypoint directly to exercise its dual-mode switcher.
// ignore: avoid_relative_lib_imports
import '../../example/lib/main.dart';
// Import example browser widget to scope bottom sheet assertions.
// ignore: avoid_relative_lib_imports
import '../../example/lib/src/exercise_browser.dart';
// Import example thumbnail widget directly to verify preview rendering & disposal.
// ignore: avoid_relative_lib_imports
import '../../example/lib/src/exercise_thumbnail.dart';
import '../test_helpers.dart';

class _SpyDataSource extends MemoryExerciseDataSource {
  _SpyDataSource({
    required super.catalog,
    required super.clips,
    required super.rigs,
    required super.equipment,
    required super.skins,
    super.anatomy,
    this.failCatalog = false,
  });

  final bool failCatalog;
  bool disposed = false;

  @override
  Future<List<Exercise>> loadCatalog() async {
    if (failCatalog) {
      throw const ExerciseDataException('Failed to load catalog.json');
    }
    return super.loadCatalog();
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

void main() {
  final synRig = buildSyntheticRig();
  final synEq = buildSyntheticEquipment();
  final synClip = buildSyntheticClip(
    rigHash: synRig.sha256Hex,
    prop: 'bar-heavy',
  );

  Exercise makeExercise(
    String id,
    String name, {
    List<Map<String, Object?>> muscles = const [
      {'name': 'Chest', 'share': 1.0},
    ],
    String? set,
  }) {
    return Exercise.fromJson({
      'id': id,
      'name': name,
      'muscles': muscles,
      'mistakes': const [
        {'id': 'flare', 'region': 'elbows', 'label': 'Flaring elbows'},
      ],
      'frames': 2,
      'fps': 30,
      if (set != null) 'set': set,
    });
  }

  _SpyDataSource createSpySource(
    List<Exercise> catalog, {
    bool failCatalog = false,
  }) {
    return _SpyDataSource(
      catalog: catalog,
      clips: {
        for (final ex in catalog) '${ex.id}-male': synClip,
      },
      rigs: {'body-grip-male': (json: synRig.json, bin: synRig.bin)},
      equipment: {'bar-heavy': synEq},
      skins: {ExerciseSex.male: Uint8List(0)},
      failCatalog: failCatalog,
    );
  }

  group('createExampleDataSource', () {
    test('returns RemoteExerciseDataSource for remote mode', () {
      final ds = createExampleDataSource(ExampleDataMode.remote);
      addTearDown(ds.dispose);
      expect(ds, isA<RemoteExerciseDataSource>());
      final remote = ds as RemoteExerciseDataSource;
      expect(remote.cacheDir, isNull);
    });

    test('configures cacheDir on remote mode when provided', () async {
      final tempDir = await Directory.systemTemp.createTemp('ex3d_cache_');
      addTearDown(() => tempDir.delete(recursive: true));

      final ds = createExampleDataSource(
        ExampleDataMode.remote,
        cacheDir: tempDir.path,
      );
      addTearDown(ds.dispose);
      expect(ds, isA<RemoteExerciseDataSource>());
      expect((ds as RemoteExerciseDataSource).cacheDir?.path, tempDir.path);
    });

    test('returns AssetExerciseDataSource for local mode by default', () {
      final ds = createExampleDataSource(ExampleDataMode.local);
      addTearDown(ds.dispose);
      expect(ds, isA<AssetExerciseDataSource>());
      expect((ds as AssetExerciseDataSource).prefix, 'assets/exercises');
    });

    test('returns FileExerciseDataSource for local mode when dataDir is set',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('ex3d_data_');
      addTearDown(() => tempDir.delete(recursive: true));

      final ds = createExampleDataSource(
        ExampleDataMode.local,
        dataDir: tempDir.path,
      );
      addTearDown(ds.dispose);
      expect(ds, isA<FileExerciseDataSource>());
      expect(
        (ds as FileExerciseDataSource).rootDirectory.path,
        tempDir.path,
      );
    });
  });

  Future<void> settleFrames(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('ExercisePlayerExampleApp dual-mode switcher', () {
    testWidgets(
      'switches between Remote and Local, disposes prior source, resets state',
      (tester) async {
        final remoteCatalog = [
          makeExercise('barbell-bench-press', 'Barbell Bench Press'),
          makeExercise('remote-only-fly', 'Remote Only Fly'),
        ];
        final localCatalog = [
          makeExercise('barbell-bench-press', 'Barbell Bench Press'),
          makeExercise('push-up', 'Push-up'),
        ];

        final created = <({ExampleDataMode mode, _SpyDataSource source})>[];

        await tester.pumpWidget(
          ExercisePlayerExampleApp(
            dataSourceFactory: (mode) {
              final source = createSpySource(
                mode == ExampleDataMode.remote ? remoteCatalog : localCatalog,
              );
              created.add((mode: mode, source: source));
              return source;
            },
          ),
        );

        await settleFrames(tester);

        expect(created, hasLength(1));
        expect(created.first.mode, ExampleDataMode.remote);
        expect(created.first.source.disposed, isFalse);
        expect(find.text('Barbell Bench Press'), findsOneWidget);

        // Select a muscle and a mistake before switching modes.
        await tester.tap(find.widgetWithText(ChoiceChip, 'Chest'));
        await tester.pump();
        await tester.tap(find.widgetWithText(ChoiceChip, 'Flaring elbows'));
        await tester.pump();
        expect(find.byType(FilterChip), findsOneWidget);

        // Switch to Local mode.
        await tester.tap(find.text('Local'));
        await settleFrames(tester);

        expect(created, hasLength(2));
        expect(created[0].source.disposed, isTrue);
        expect(created[1].mode, ExampleDataMode.local);
        expect(created[1].source.disposed, isFalse);

        // Mistake and muscle selections were reset on mode switch.
        expect(find.byType(FilterChip), findsNothing);
        final allMusclesChip = tester.widget<ChoiceChip>(
          find.widgetWithText(ChoiceChip, 'All muscles'),
        );
        expect(allMusclesChip.selected, isTrue);
        final goodFormChip = tester.widget<ChoiceChip>(
          find.widgetWithText(ChoiceChip, 'Good form'),
        );
        expect(goodFormChip.selected, isTrue);

        // Switch back to Remote mode.
        await tester.tap(find.text('Remote'));
        await settleFrames(tester);

        expect(created, hasLength(3));
        expect(created[1].source.disposed, isTrue);
        expect(created[2].mode, ExampleDataMode.remote);
        expect(created[2].source.disposed, isFalse);
      },
    );

    testWidgets(
      'shows setup instructions on local failure and keeps mode switcher usable',
      (tester) async {
        final remoteCatalog = [
          makeExercise('barbell-bench-press', 'Barbell Bench Press'),
        ];

        await tester.pumpWidget(
          ExercisePlayerExampleApp(
            initialMode: ExampleDataMode.local,
            dataSourceFactory: (mode) {
              return createSpySource(
                remoteCatalog,
                failCatalog: mode == ExampleDataMode.local,
              );
            },
          ),
        );

        await settleFrames(tester);

        expect(
          find.textContaining('exercise_player_3d:dataset fetch'),
          findsOneWidget,
        );

        // Switch to Remote mode and verify recovery.
        await tester.tap(find.text('Remote'));
        await settleFrames(tester);

        expect(find.text('Barbell Bench Press'), findsOneWidget);
        expect(
          find.textContaining('exercise_player_3d:dataset fetch'),
          findsNothing,
        );
      },
    );
  });

  group('ExercisePlayerExampleApp responsive search & filter', () {
    List<Exercise> buildSampleCatalog() => [
          makeExercise(
            'barbell-bench-press',
            'Barbell Bench Press',
            muscles: const [
              {'name': 'Chest', 'share': 1.0},
              {'name': 'Triceps', 'share': 0.6},
            ],
            set: 'f_bench',
          ),
          makeExercise(
            'dumbbell-curl',
            'Dumbbell Curl',
            muscles: const [
              {'name': 'Biceps', 'share': 1.0},
              {'name': 'Forearms', 'share': 0.5},
            ],
            set: 'c_pull',
          ),
          makeExercise(
            'push-up',
            'Push Up',
            muscles: const [
              {'name': 'Chest', 'share': 1.0},
              {'name': 'Core', 'share': 0.4},
            ],
            set: 'g_push',
          ),
        ];

    testWidgets(
      'wide viewport shows side panel, filters catalog, keeps player on 0 matches, and clears filters',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final catalog = buildSampleCatalog();

        await tester.pumpWidget(
          ExercisePlayerExampleApp(
            dataSourceFactory: (_) => createSpySource(catalog),
          ),
        );
        await settleFrames(tester);

        expect(find.text('Showing 3 of 3'), findsOneWidget);
        expect(find.byType(TextField), findsOneWidget);

        // Search narrows list and selecting another exercise updates player.
        await tester.enterText(find.byType(TextField), 'curl');
        await tester.pump();

        expect(find.text('Showing 1 of 3'), findsOneWidget);
        expect(find.text('Dumbbell Curl'), findsOneWidget);
        expect(find.text('Push Up'), findsNothing);

        // Search clear icon clears the query via controller sync.
        await tester.tap(find.byTooltip('Clear search'));
        await tester.pump();
        expect(find.text('Showing 3 of 3'), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller?.text,
          isEmpty,
        );

        // Re-search and select another exercise to update player.
        await tester.enterText(find.byType(TextField), 'curl');
        await tester.pump();
        await tester.tap(find.text('Dumbbell Curl'));
        await settleFrames(tester);

        expect(
          tester
              .widget<ExercisePlayer3D>(find.byType(ExercisePlayer3D))
              .exercise
              ?.id,
          'dumbbell-curl',
        );

        // Enter unmatched query: player keeps playing selected exercise.
        await tester.enterText(find.byType(TextField), 'nonexistent');
        await tester.pump();

        expect(find.text('Showing 0 of 3'), findsOneWidget);
        expect(find.text('No exercises match your filters'), findsOneWidget);
        expect(
          tester
              .widget<ExercisePlayer3D>(find.byType(ExercisePlayer3D))
              .exercise
              ?.id,
          'dumbbell-curl',
        );

        // Clear filters restores full list.
        await tester.tap(find.text('Clear filters'));
        await tester.pump();

        expect(find.text('Showing 3 of 3'), findsOneWidget);
        expect(find.text('Push Up'), findsOneWidget);

        // Filter by muscle + primary only.
        await tester.tap(
          find.descendant(
            of: find.byType(DropdownButton<String?>),
            matching: find.text('All muscles'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Core').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Showing 1 of 3'), findsOneWidget);
        expect(find.text('Primary only'), findsOneWidget);

        await tester.tap(find.text('Primary only'));
        await tester.pump();

        expect(find.text('Showing 0 of 3'), findsOneWidget);

        // Header Clear button resets active filters.
        await tester.tap(find.text('Clear'));
        await tester.pump();
        expect(find.text('Showing 3 of 3'), findsOneWidget);
        expect(find.text('Primary only'), findsNothing);
      },
    );

    testWidgets(
      'narrow viewport opens modal bottom sheet, updates filter badge, and resets filters on mode switch',
      (tester) async {
        tester.view.physicalSize = const Size(600, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final remoteCatalog = buildSampleCatalog();
        final localCatalog = [
          makeExercise(
            'barbell-bench-press',
            'Barbell Bench Press',
            set: 'f_bench',
          ),
          makeExercise(
            'push-up',
            'Push Up',
            set: 'g_push',
          ),
        ];

        await tester.pumpWidget(
          ExercisePlayerExampleApp(
            dataSourceFactory: (mode) => createSpySource(
              mode == ExampleDataMode.remote ? remoteCatalog : localCatalog,
            ),
          ),
        );
        await settleFrames(tester);

        // Side panel is hidden; compact bar shows active exercise without badge.
        expect(find.byType(TextField), findsNothing);
        expect(find.text('Barbell Bench Press'), findsOneWidget);
        expect(find.byKey(const Key('active_filter_badge')), findsNothing);

        // Tap compact selector to open bottom sheet.
        await tester.tap(find.byKey(const Key('exercise_selector_bar')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Showing 3 of 3'), findsOneWidget);

        // Live text search inside bottom sheet narrows results and clears.
        await tester.enterText(find.byType(TextField), 'bench');
        await tester.pump();
        expect(find.text('Showing 1 of 3'), findsOneWidget);
        expect(find.text('Push Up'), findsNothing);

        await tester.tap(find.byTooltip('Clear search'));
        await tester.pump();
        expect(find.text('Showing 3 of 3'), findsOneWidget);

        // Filter inside bottom sheet by category.
        await tester.tap(find.text('All categories'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Pull').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Showing 1 of 3'), findsOneWidget);

        // Select matching exercise; sheet closes and badge shows 1 active filter.
        await tester.tap(find.text('Dumbbell Curl'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byType(TextField), findsNothing);
        expect(
          tester
              .widget<ExercisePlayer3D>(find.byType(ExercisePlayer3D))
              .exercise
              ?.id,
          'dumbbell-curl',
        );
        expect(find.byKey(const Key('active_filter_badge')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('active_filter_badge')),
            matching: find.text('1'),
          ),
          findsOneWidget,
        );

        // Switching to Local mode resets filters and removes badge.
        await tester.tap(find.text('Local'));
        await settleFrames(tester);

        expect(find.byKey(const Key('active_filter_badge')), findsNothing);
        await tester.tap(find.byKey(const Key('exercise_selector_bar')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Showing 2 of 2'), findsOneWidget);
      },
    );
  });

  group('ExercisePlayerExampleApp thumbnail previews', () {
    Future<void> settleThumbnails(
      WidgetTester tester, {
      required int expectedImages,
      Finder? within,
    }) async {
      final imageFinder = within == null
          ? find.byType(Image)
          : find.descendant(of: within, matching: find.byType(Image));
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (imageFinder.evaluate().length < expectedImages &&
          DateTime.now().isBefore(deadline)) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      await tester.pump();
    }

    testWidgets(
      'wide viewport renders 48x48 previews, survives filtering, and disposes cache across mode switches',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final remoteCatalog = [
          makeExercise('barbell-bench-press', 'Barbell Bench Press'),
          makeExercise('dumbbell-curl', 'Dumbbell Curl'),
        ];
        final localCatalog = [
          makeExercise('push-up', 'Push Up'),
        ];

        await tester.pumpWidget(
          ExercisePlayerExampleApp(
            dataSourceFactory: (mode) => createSpySource(
              mode == ExampleDataMode.remote ? remoteCatalog : localCatalog,
            ),
          ),
        );
        await settleFrames(tester);
        await settleThumbnails(tester, expectedImages: 2);

        final widePreviews = tester
            .widgetList<ExerciseThumbnailPreview>(
              find.byType(ExerciseThumbnailPreview),
            )
            .toList();
        expect(widePreviews, hasLength(2));
        expect(widePreviews.every((p) => p.size == 48), isTrue);
        final remoteCache = widePreviews.first.cache;
        expect(remoteCache.isDisposed, isFalse);
        expect(find.byType(Image), findsNWidgets(2));

        // Thumbnails survive filtering (narrowing and clearing search).
        await tester.enterText(find.byType(TextField), 'curl');
        await tester.pump();
        expect(find.byType(ExerciseThumbnailPreview), findsOneWidget);
        expect(find.byType(Image), findsOneWidget);

        await tester.tap(find.byTooltip('Clear search'));
        await tester.pump();
        expect(find.byType(ExerciseThumbnailPreview), findsNWidgets(2));
        expect(find.byType(Image), findsNWidgets(2));

        // Switch to Local: previous cache is disposed, new cache is active.
        await tester.tap(find.text('Local'));
        await settleFrames(tester);
        await settleThumbnails(tester, expectedImages: 1);

        expect(remoteCache.isDisposed, isTrue);
        final localPreviews = tester
            .widgetList<ExerciseThumbnailPreview>(
              find.byType(ExerciseThumbnailPreview),
            )
            .toList();
        expect(localPreviews, hasLength(1));
        final localCache = localPreviews.first.cache;
        expect(localCache, isNot(same(remoteCache)));
        expect(localCache.isDisposed, isFalse);
        expect(find.byType(Image), findsOneWidget);

        // Switch back to Remote: Local cache is disposed and Remote thumbnails render.
        await tester.tap(find.text('Remote'));
        await settleFrames(tester);
        await settleThumbnails(tester, expectedImages: 2);

        expect(localCache.isDisposed, isTrue);
        final remoteAgainPreviews = tester
            .widgetList<ExerciseThumbnailPreview>(
              find.byType(ExerciseThumbnailPreview),
            )
            .toList();
        expect(remoteAgainPreviews, hasLength(2));
        expect(remoteAgainPreviews.first.cache, isNot(same(localCache)));
        expect(remoteAgainPreviews.first.cache.isDisposed, isFalse);
        expect(find.byType(Image), findsNWidgets(2));
      },
    );

    testWidgets(
      'narrow viewport renders 32x32 compact selector preview and 48x48 bottom sheet previews',
      (tester) async {
        tester.view.physicalSize = const Size(600, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final catalog = [
          makeExercise('barbell-bench-press', 'Barbell Bench Press'),
          makeExercise('dumbbell-curl', 'Dumbbell Curl'),
        ];

        await tester.pumpWidget(
          ExercisePlayerExampleApp(
            dataSourceFactory: (_) => createSpySource(catalog),
          ),
        );
        await settleFrames(tester);
        await settleThumbnails(
          tester,
          expectedImages: 1,
          within: find.byKey(const Key('exercise_selector_bar')),
        );

        final compactPreview = tester.widget<ExerciseThumbnailPreview>(
          find.descendant(
            of: find.byKey(const Key('exercise_selector_bar')),
            matching: find.byType(ExerciseThumbnailPreview),
          ),
        );
        expect(compactPreview.size, 32);
        expect(
          find.descendant(
            of: find.byKey(const Key('exercise_selector_bar')),
            matching: find.byType(Image),
          ),
          findsOneWidget,
        );

        // Open bottom sheet and verify 48x48 previews render for catalog rows.
        await tester.tap(find.byKey(const Key('exercise_selector_bar')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await settleThumbnails(
          tester,
          expectedImages: 2,
          within: find.byType(ExerciseBrowser),
        );

        final sheetPreviews = tester
            .widgetList<ExerciseThumbnailPreview>(
              find.descendant(
                of: find.byType(ExerciseBrowser),
                matching: find.byType(ExerciseThumbnailPreview),
              ),
            )
            .toList();
        expect(sheetPreviews, hasLength(2));
        expect(sheetPreviews.every((p) => p.size == 48), isTrue);
        expect(
          find.descendant(
            of: find.byType(ExerciseBrowser),
            matching: find.byType(Image),
          ),
          findsNWidgets(2),
        );
      },
    );
  });

  group('ExercisePlayerExampleApp Muscle Map tab', () {
    ({String json, Uint8List bin}) buildStandingTestRig() {
      const vertices = <List<double>>[
        // Triangle 0 (front, z = +0.2)
        [-0.3, 0.5, 0.2],
        [0.3, 0.5, 0.2],
        [0.0, 1.3, 0.2],
        // Triangle 1 (back, z = -0.2)
        [-0.3, 0.5, -0.2],
        [0.3, 0.5, -0.2],
        [0.0, 1.3, -0.2],
      ];
      const triIndices = <int>[0, 1, 2, 3, 4, 5];
      final vertCount = vertices.length;
      final weld = Uint16List.fromList(List<int>.generate(vertCount, (i) => i));
      final uv = Uint16List(vertCount * 2);
      final indices = Uint16List.fromList(triIndices);
      final spans = Uint8List.fromList(List<int>.filled(vertCount, 1));
      final bones = Uint8List(vertCount);
      final bind = Float32List(vertCount * 4);
      for (var i = 0; i < vertCount; i++) {
        bind[i * 4] = vertices[i][0];
        bind[i * 4 + 1] = vertices[i][1];
        bind[i * 4 + 2] = vertices[i][2];
        bind[i * 4 + 3] = 1.0;
      }

      final builder = BytesBuilder();
      final layout = <String, List<int>>{};
      void addSection(String name, TypedData data, {int align = 4}) {
        final rem = builder.length % align;
        if (rem != 0) builder.add(Uint8List(align - rem));
        final offset = builder.length;
        final raw =
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        builder.add(raw);
        layout[name] = [offset, raw.length];
      }

      addSection('weld', weld, align: 2);
      addSection('uv', uv, align: 2);
      addSection('indices', indices, align: 2);
      addSection('spans', spans, align: 1);
      addSection('bones', bones, align: 1);
      addSection('bind', bind);

      return (
        json: jsonEncode({
          'layout': layout,
          'joints': ['pelvis'],
          'counts': [triIndices.length],
          'colors': [0xBDC6C7],
        }),
        bin: builder.toBytes(),
      );
    }

    _SpyDataSource createAnatomySpySource(List<Exercise> catalog) {
      final standingRig = buildStandingTestRig();
      final encodedAnatomy = AnatomyParser.encode(
        BodyAnatomy(
          rig: 'body-palm-flat-male',
          muscles: const ['Chest', 'Upper Back'],
          counts: const [1, 1],
          faces: Uint16List.fromList([0, 1]),
        ),
      );
      final anatomyPair = (
        json: encodedAnatomy.headerJson,
        bin: encodedAnatomy.binary,
      );
      return _SpyDataSource(
        catalog: catalog,
        clips: {
          for (final ex in catalog) '${ex.id}-male': synClip,
        },
        rigs: {
          'body-grip-male': (json: synRig.json, bin: synRig.bin),
          'body-palm-flat-male': standingRig,
        },
        equipment: {'bar-heavy': synEq},
        skins: {ExerciseSex.male: Uint8List(0)},
        anatomy: {ExerciseSex.male: anatomyPair},
      );
    }

    testWidgets(
      'switches to Muscle Map tab, syncs chip & 3D tap selection, and supports Front/Back/Reset controls',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final catalog = [
          makeExercise('barbell-bench-press', 'Barbell Bench Press'),
        ];

        await tester.pumpWidget(
          ExercisePlayerExampleApp(
            dataSourceFactory: (_) => createAnatomySpySource(catalog),
          ),
        );
        await settleFrames(tester);

        expect(find.byType(ExercisePlayer3D), findsOneWidget);
        expect(find.byType(MuscleMap3D), findsNothing);

        // Switch to Muscle Map tab.
        await tester.tap(find.text('Muscle Map'));
        await settleFrames(tester);

        expect(find.byType(MuscleMap3D), findsOneWidget);
        expect(find.byType(ExercisePlayer3D), findsNothing);
        expect(
          find.text('Tap a muscle or chip to inspect'),
          findsOneWidget,
        );
        expect(find.widgetWithText(ChoiceChip, 'Chest 95%'), findsOneWidget);
        expect(
          find.widgetWithText(ChoiceChip, 'Front Delts 72%'),
          findsOneWidget,
        );
        expect(find.widgetWithText(ChoiceChip, 'Calves 35%'), findsOneWidget);

        // Tapping a muscle chip updates readout and controller selection.
        await tester.tap(find.widgetWithText(ChoiceChip, 'Chest 95%'));
        await tester.pump();
        expect(find.text('Selected: Chest (95%)'), findsOneWidget);
        expect(
          tester
              .widget<ChoiceChip>(
                find.widgetWithText(ChoiceChip, 'Chest 95%'),
              )
              .selected,
          isTrue,
        );

        // Tapping the selected chip again clears selection.
        await tester.tap(find.widgetWithText(ChoiceChip, 'Chest 95%'));
        await tester.pump();
        expect(
          find.text('Tap a muscle or chip to inspect'),
          findsOneWidget,
        );

        // Tapping the front 3D mesh selects Chest and syncs chip state.
        await tester.tap(find.byType(MuscleMap3D));
        await tester.pump();
        expect(find.text('Selected: Chest (95%)'), findsOneWidget);
        expect(
          tester
              .widget<ChoiceChip>(
                find.widgetWithText(ChoiceChip, 'Chest 95%'),
              )
              .selected,
          isTrue,
        );

        // Front / Back / Reset camera buttons work without errors, and tapping
        // the back mesh picks an unworked muscle ('Upper Back' -> 0%).
        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(MuscleMap3D));
        await tester.pump();
        expect(find.text('Selected: Upper Back (0%)'), findsOneWidget);

        await tester.tap(find.text('Front'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Reset'));
        await tester.pumpAndSettle();

        // Switching back to Exercises tab restores ExercisePlayer3D.
        await tester.tap(find.text('Exercises'));
        await settleFrames(tester);
        expect(find.byType(ExercisePlayer3D), findsOneWidget);
        expect(find.byType(MuscleMap3D), findsNothing);
      },
    );

    testWidgets(
      'supports workout presets and intensity slider for selected muscle',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final catalog = [
          makeExercise('barbell-bench-press', 'Barbell Bench Press'),
        ];

        await tester.pumpWidget(
          ExercisePlayerExampleApp(
            dataSourceFactory: (_) => createAnatomySpySource(catalog),
          ),
        );
        await settleFrames(tester);

        await tester.tap(find.text('Muscle Map'));
        await settleFrames(tester);

        // Full Body preset active initially; slider hidden until a muscle is selected.
        expect(
          tester
              .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Full Body'))
              .selected,
          isTrue,
        );
        expect(find.byKey(const Key('muscle_intensity_slider')), findsNothing);

        // Switch to Push preset -> updates worked muscle chips and clears selection.
        await tester.tap(find.widgetWithText(ChoiceChip, 'Push'));
        await tester.pump();
        expect(find.widgetWithText(ChoiceChip, 'Chest 100%'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Quads 80%'), findsNothing);

        // Select Chest -> slider appears at 1.0 and updates activation live.
        await tester.tap(find.widgetWithText(ChoiceChip, 'Chest 100%'));
        await tester.pump();
        final sliderFinder = find.byKey(const Key('muscle_intensity_slider'));
        expect(sliderFinder, findsOneWidget);
        expect(tester.widget<Slider>(sliderFinder).value, closeTo(1.0, 1e-6));

        tester.widget<Slider>(sliderFinder).onChanged?.call(0.5);
        await tester.pump();
        expect(find.text('Selected: Chest (50%)'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Chest 50%'), findsOneWidget);

        // Clear preset removes all active muscle chips.
        final clearChip = find.widgetWithText(ChoiceChip, 'Clear');
        await tester.ensureVisible(clearChip);
        await tester.pump();
        await tester.tap(clearChip);
        await tester.pump();
        expect(find.widgetWithText(ChoiceChip, 'Chest 50%'), findsNothing);
        expect(find.byKey(const Key('muscle_intensity_slider')), findsNothing);
      },
    );
  });
}
