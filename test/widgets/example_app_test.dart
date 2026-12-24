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
import '../test_helpers.dart';

class _SpyDataSource extends MemoryExerciseDataSource {
  _SpyDataSource({
    required super.catalog,
    required super.clips,
    required super.rigs,
    required super.equipment,
    required super.skins,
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

  Exercise makeExercise(String id, String name) {
    return Exercise.fromJson({
      'id': id,
      'name': name,
      'muscles': const [
        {'name': 'Chest', 'share': 1.0},
      ],
      'mistakes': const [
        {'id': 'flare', 'region': 'elbows', 'label': 'Flaring elbows'},
      ],
      'frames': 2,
      'fps': 30,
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
}
