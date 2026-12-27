import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a two-triangle rig facing `+Z` (triangle 0 at `z = +0.2`) and `-Z`
/// (triangle 1 at `z = -0.2`) centered at `(0, 0.9, 0)` for front/back hit tests.
({String json, Uint8List bin}) _buildAnatomyRig() {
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
  const triIndices = <int>[
    0, 1, 2, // tri 0
    3, 4, 5, // tri 1
  ];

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
    final raw = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    builder.add(raw);
    layout[name] = [offset, raw.length];
  }

  addSection('weld', weld, align: 2);
  addSection('uv', uv, align: 2);
  addSection('indices', indices, align: 2);
  addSection('spans', spans, align: 1);
  addSection('bones', bones, align: 1);
  addSection('bind', bind);

  final bin = builder.toBytes();
  final jsonStr = jsonEncode({
    'layout': layout,
    'joints': ['pelvis'],
    'counts': [triIndices.length],
    'colors': [0xBDC6C7],
  });
  return (json: jsonStr, bin: bin);
}

({String json, Uint8List bin}) _buildAnatomyPair({
  required String rigName,
  List<String> muscles = const ['Chest', 'Upper Back'],
}) {
  final encoded = AnatomyParser.encode(
    BodyAnatomy(
      rig: rigName,
      muscles: muscles,
      counts: const [1, 1],
      faces: Uint16List.fromList([0, 1]),
    ),
  );
  return (json: encoded.headerJson, bin: encoded.binary);
}

class _SpyDataSource extends MemoryExerciseDataSource {
  _SpyDataSource({
    required super.rigs,
    required super.skins,
    required super.anatomy,
    this.loadGate,
  });

  Completer<void>? loadGate;
  int loadMuscleMapSceneCount = 0;

  @override
  Future<MuscleMapSceneAssets> loadMuscleMapScene(
    ExerciseSex sex, {
    String? rigName,
  }) async {
    loadMuscleMapSceneCount++;
    final gate = loadGate;
    if (gate != null) {
      await gate.future;
    }
    return super.loadMuscleMapScene(sex, rigName: rigName);
  }
}

void main() {
  final rigPair = _buildAnatomyRig();

  _SpyDataSource createDataSource({Completer<void>? loadGate}) {
    return _SpyDataSource(
      loadGate: loadGate,
      rigs: {
        'body-palm-flat-male': rigPair,
        'body-palm-flat-female': rigPair,
      },
      skins: {
        ExerciseSex.male: Uint8List(0),
        ExerciseSex.female: Uint8List(0),
      },
      anatomy: {
        ExerciseSex.male: _buildAnatomyPair(rigName: 'body-palm-flat-male'),
        ExerciseSex.female: _buildAnatomyPair(
          rigName: 'body-palm-flat-female',
          muscles: const ['Glutes', 'Hamstrings'],
        ),
      },
    );
  }

  group('MuscleMap3D widget', () {
    testWidgets(
      'shows loading placeholder, transitions to rendered state, and fires onReady',
      (tester) async {
        final gate = Completer<void>();
        final dataSource = createDataSource(loadGate: gate);
        BodyAnatomy? readyAnatomy;

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: 300,
              height: 300,
              child: MuscleMap3D(
                dataSource: dataSource,
                theme: ExerciseTheme.slateDark,
                loadingBuilder: (_) => const Text('Loading anatomy...'),
                onReady: (anatomy) => readyAnatomy = anatomy,
              ),
            ),
          ),
        );

        expect(find.text('Loading anatomy...'), findsOneWidget);
        expect(readyAnatomy, isNull);

        gate.complete();
        await tester.pumpAndSettle();

        expect(find.text('Loading anatomy...'), findsNothing);
        expect(find.byType(CustomPaint), findsOneWidget);
        expect(readyAnatomy, isNotNull);
        expect(readyAnatomy!.muscles, equals(['Chest', 'Upper Back']));
      },
    );

    testWidgets(
      'uses default ColoredBox loading placeholder when loadingBuilder is omitted',
      (tester) async {
        final gate = Completer<void>();
        final dataSource = createDataSource(loadGate: gate);

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MuscleMap3D(
              dataSource: dataSource,
              theme: ExerciseTheme.slateDark,
            ),
          ),
        );

        final box = tester.widget<ColoredBox>(find.byType(ColoredBox));
        expect(box.color, ExerciseTheme.slateDark.middle);

        gate.complete();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'renders default and custom error UI and invokes onError on load failure',
      (tester) async {
        Object? capturedError;
        StackTrace? capturedStack;

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MuscleMap3D(
              dataSource: MemoryExerciseDataSource(),
              onError: (err, st) {
                capturedError = err;
                capturedStack = st;
              },
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(capturedError, isA<ExerciseDataException>());
        expect(capturedStack, isNotNull);
        expect(
          find.textContaining('Unable to load muscle map'),
          findsOneWidget,
        );

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MuscleMap3D(
              dataSource: MemoryExerciseDataSource(),
              errorBuilder: (_, err) => Text('Custom error: $err'),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(find.textContaining('Custom error:'), findsOneWidget);
      },
    );

    testWidgets(
      'reloads rig, skin, and anatomy cleanly when sex changes',
      (tester) async {
        final dataSource = createDataSource();
        final controller = MuscleMapController();
        addTearDown(controller.dispose);
        final readyLog = <BodyAnatomy>[];

        Widget buildForSex(ExerciseSex sex) {
          return Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: 300,
              height: 300,
              child: MuscleMap3D(
                dataSource: dataSource,
                sex: sex,
                controller: controller,
                onReady: readyLog.add,
              ),
            ),
          );
        }

        await tester.pumpWidget(buildForSex(ExerciseSex.male));
        await tester.pumpAndSettle();

        expect(readyLog, hasLength(1));
        expect(readyLog.last.rig, 'body-palm-flat-male');
        expect(controller.isReady, isTrue);
        expect(controller.availableMuscles, equals(['Chest', 'Upper Back']));

        await tester.pumpWidget(buildForSex(ExerciseSex.female));
        await tester.pumpAndSettle();

        expect(readyLog, hasLength(2));
        expect(readyLog.last.rig, 'body-palm-flat-female');
        expect(controller.availableMuscles, equals(['Glutes', 'Hamstrings']));
        expect(dataSource.loadMuscleMapSceneCount, 2);
      },
    );

    testWidgets(
      'updates selectedMuscle and muscleActivations without reloading assets',
      (tester) async {
        final dataSource = createDataSource();

        Widget buildMap({
          Map<String, double> activations = const {},
          String? selectedMuscle,
          ExerciseTheme theme = ExerciseTheme.softBlue,
        }) {
          return Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: 300,
              height: 300,
              child: MuscleMap3D(
                dataSource: dataSource,
                muscleActivations: activations,
                selectedMuscle: selectedMuscle,
                theme: theme,
              ),
            ),
          );
        }

        await tester.pumpWidget(buildMap(activations: const {'Chest': 0.5}));
        await tester.pumpAndSettle();
        expect(dataSource.loadMuscleMapSceneCount, 1);

        await tester.pumpWidget(
          buildMap(
            activations: const {'Chest': 0.9, 'Upper Back': 0.4},
            selectedMuscle: 'Chest',
          ),
        );
        await tester.pump();
        expect(dataSource.loadMuscleMapSceneCount, 1);

        final semantics = tester.getSemantics(find.byType(MuscleMap3D));
        expect(semantics.label, contains('Chest'));

        await tester.pumpWidget(
          buildMap(
            activations: const {'Chest': 0.9, 'Upper Back': 0.4},
            theme: ExerciseTheme.slateDark,
          ),
        );
        await tester.pump();
        expect(dataSource.loadMuscleMapSceneCount, 1);
      },
    );

    testWidgets(
      'controller commands selectMuscle, showFront, showBack, resetCamera work and respect disableAnimations',
      (tester) async {
        final dataSource = createDataSource();
        final controller = MuscleMapController();
        addTearDown(controller.dispose);
        var notifications = 0;
        controller.addListener(() => notifications++);

        expect(controller.isReady, isFalse);
        expect(controller.availableMuscles, isEmpty);

        final tapped = <String?>[];

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Center(
                child: SizedBox(
                  width: 300,
                  height: 300,
                  child: MuscleMap3D(
                    dataSource: dataSource,
                    controller: controller,
                    autoOrbit: true,
                    onMuscleSelected: tapped.add,
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();

        expect(controller.isReady, isTrue);
        expect(controller.availableMuscles, equals(['Chest', 'Upper Back']));
        expect(
          () => controller.availableMuscles.add('Quads'),
          throwsUnsupportedError,
        );
        // disableAnimations disables autoOrbit so zero active tickers remain.
        expect(tester.binding.transientCallbackCount, 0);

        final finder = find.byType(MuscleMap3D);
        await tester.tapAt(tester.getCenter(finder));
        await tester.pump();
        expect(tapped.last, 'Chest');

        // showBack jumps immediately when disableAnimations is true.
        controller.showBack();
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);

        await tester.tapAt(tester.getCenter(finder));
        await tester.pump();
        expect(tapped.last, 'Upper Back');

        // showFront jumps immediately back to +Z.
        controller.showFront();
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);

        await tester.tapAt(tester.getCenter(finder));
        await tester.pump();
        expect(tapped.last, 'Chest');

        // selectMuscle notifies on change and no-ops when unchanged.
        final beforeSelect = notifications;
        controller.selectMuscle('Upper Back');
        expect(controller.selectedMuscle, 'Upper Back');
        expect(notifications, beforeSelect + 1);
        controller.selectMuscle('Upper Back');
        expect(notifications, beforeSelect + 1);
        await tester.pump();
        expect(tester.getSemantics(finder).label, contains('Upper Back'));

        // resetCamera jumps to initial front framing.
        controller.showBack();
        await tester.pump();
        controller.resetCamera();
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);

        await tester.tapAt(tester.getCenter(finder));
        await tester.pump();
        expect(tapped.last, 'Chest');
      },
    );

    testWidgets(
      'animates camera transitions when animations are enabled and settles cleanly',
      (tester) async {
        final dataSource = createDataSource();
        final controller = MuscleMapController();
        addTearDown(controller.dispose);
        final tapped = <String?>[];

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: 300,
                height: 300,
                child: MuscleMap3D(
                  dataSource: dataSource,
                  controller: controller,
                  onMuscleSelected: tapped.add,
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(tester.binding.transientCallbackCount, 0);

        controller.showBack();
        await tester.pump();
        expect(tester.binding.transientCallbackCount, greaterThan(0));

        await tester.pumpAndSettle();
        expect(tester.binding.transientCallbackCount, 0);

        await tester.tapAt(tester.getCenter(find.byType(MuscleMap3D)));
        await tester.pump();
        expect(tapped.last, 'Upper Back');
      },
    );

    testWidgets(
      'tapping background invokes onMuscleSelected with null and supports orbit/scroll',
      (tester) async {
        final dataSource = createDataSource();
        final tapped = <String?>[];

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: 300,
                height: 300,
                child: MuscleMap3D(
                  dataSource: dataSource,
                  onMuscleSelected: tapped.add,
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        final finder = find.byType(MuscleMap3D);
        // Tap top-left corner (misses body geometry).
        final topLeft = tester.getTopLeft(finder) + const Offset(4, 4);
        await tester.tapAt(topLeft);
        await tester.pump();
        expect(tapped, equals([null]));

        // Orbit drag & scroll zoom complete cleanly.
        await tester.drag(finder, const Offset(40, -20));
        await tester.pump();
        final center = tester.getCenter(finder);
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(0, -40),
          ),
        );
        await tester.pump();
      },
    );

    testWidgets('exposes accessible Semantics label and hint', (tester) async {
      final dataSource = createDataSource();

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 300,
            height: 300,
            child: MuscleMap3D(
              dataSource: dataSource,
              sex: ExerciseSex.female,
              selectedMuscle: 'Hamstrings',
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      final semantics = tester.getSemantics(find.byType(MuscleMap3D));
      expect(
        semantics.label,
        'Interactive 3D muscle map (female), selected: Hamstrings',
      );
      expect(
        semantics.hint,
        'Drag to orbit, pinch to zoom, tap a muscle to inspect',
      );
    });

    testWidgets(
      'ignores stale load completions when sex changes mid-load and swaps controller cleanly',
      (tester) async {
        final maleGate = Completer<void>();
        final femaleGate = Completer<void>();
        final readyLog = <BodyAnatomy>[];
        final ctrlA = MuscleMapController(selectedMuscle: 'Chest');
        final ctrlB = MuscleMapController(selectedMuscle: 'Glutes');
        addTearDown(ctrlA.dispose);
        addTearDown(ctrlB.dispose);

        final dataSource = _SpyDataSource(
          loadGate: maleGate,
          rigs: {
            'body-palm-flat-male': rigPair,
            'body-palm-flat-female': rigPair,
          },
          skins: {
            ExerciseSex.male: Uint8List(0),
            ExerciseSex.female: Uint8List(0),
          },
          anatomy: {
            ExerciseSex.male: _buildAnatomyPair(rigName: 'body-palm-flat-male'),
            ExerciseSex.female: _buildAnatomyPair(
              rigName: 'body-palm-flat-female',
              muscles: const ['Glutes', 'Hamstrings'],
            ),
          },
        );

        Widget buildWidget(ExerciseSex sex, MuscleMapController ctrl) {
          return Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: 300,
              height: 300,
              child: MuscleMap3D(
                dataSource: dataSource,
                sex: sex,
                controller: ctrl,
                onReady: readyLog.add,
              ),
            ),
          );
        }

        await tester.pumpWidget(buildWidget(ExerciseSex.male, ctrlA));

        // Switch to female while male is still pending.
        dataSource.loadGate = femaleGate;
        await tester.pumpWidget(buildWidget(ExerciseSex.female, ctrlB));

        // Complete female first, then stale male load.
        femaleGate.complete();
        await tester.pumpAndSettle();
        maleGate.complete();
        await tester.pumpAndSettle();

        expect(readyLog, hasLength(1));
        expect(readyLog.single.rig, 'body-palm-flat-female');
        expect(
          tester.getSemantics(find.byType(MuscleMap3D)).label,
          'Interactive 3D muscle map (female), selected: Glutes',
        );
      },
    );

    testWidgets(
      'syncs newly attached controller after scene load without reloading',
      (tester) async {
        final dataSource = createDataSource();
        final ctrlA = MuscleMapController();
        final ctrlB = MuscleMapController();
        addTearDown(ctrlA.dispose);
        addTearDown(ctrlB.dispose);

        Widget buildWith(MuscleMapController ctrl) {
          return Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: 300,
              height: 300,
              child: MuscleMap3D(
                dataSource: dataSource,
                controller: ctrl,
              ),
            ),
          );
        }

        await tester.pumpWidget(buildWith(ctrlA));
        await tester.pumpAndSettle();
        expect(ctrlA.isReady, isTrue);
        expect(ctrlB.isReady, isFalse);
        expect(ctrlB.availableMuscles, isEmpty);
        expect(dataSource.loadMuscleMapSceneCount, 1);

        await tester.pumpWidget(buildWith(ctrlB));
        await tester.pump();
        expect(ctrlB.isReady, isTrue);
        expect(ctrlB.availableMuscles, equals(['Chest', 'Upper Back']));
        expect(dataSource.loadMuscleMapSceneCount, 1);
      },
    );

    testWidgets('handles two-pointer pinch zoom cleanly', (tester) async {
      final dataSource = createDataSource();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 300,
              height: 300,
              child: MuscleMap3D(dataSource: dataSource),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final center = tester.getCenter(find.byType(MuscleMap3D));
      final p1 = await tester.startGesture(center + const Offset(-40, 0));
      final p2 = await tester.startGesture(center + const Offset(40, 0));
      await tester.pump();
      await p1.moveBy(const Offset(-30, 0));
      await p2.moveBy(const Offset(30, 0));
      await tester.pump();
      await p1.up();
      await p2.up();
      await tester.pump();

      expect(find.byType(CustomPaint), findsOneWidget);
    });
  });
}
