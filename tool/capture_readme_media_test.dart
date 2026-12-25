import 'dart:io';
import 'dart:ui' as ui;

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/canvas_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:exercise_player_3d/src/rendering/scene_assembler.dart';
import 'package:exercise_player_3d/src/rendering/scene_pose_helper.dart';
import 'package:exercise_player_3d/src/rendering/skin_image_cache.dart';
// Keep test compatible with both Flutter 3.27+ and 3.50+.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// Import the example app entrypoint directly to capture real app screenshots.
// ignore: avoid_relative_lib_imports
import '../example/lib/main.dart';
// Import thumbnail widget to wait for sidebar previews to finish rendering.
// ignore: avoid_relative_lib_imports
import '../example/lib/src/exercise_thumbnail.dart';

const String _assetsDir = 'example/assets/exercises';
const String _screenshotsDir = 'doc/screenshots';
const Size _desktopSize = Size(1040, 640);
const int _gifSize = 320;
const int _gifFrames = 20;

String _resolveSwiftExecutable() {
  const xcodeSwift =
      '/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift';
  if (File(xcodeSwift).existsSync()) {
    return xcodeSwift;
  }
  return 'swift';
}

Future<void> _loadMaterialFonts() async {
  final fontsDir = _findMaterialFontsDir();
  if (fontsDir == null) {
    throw StateError(
      'Unable to locate Flutter material_fonts directory. '
      'Ensure .fvm/flutter_sdk or FLUTTER_ROOT is available.',
    );
  }

  final robotoLoader = FontLoader('Roboto');
  for (final fileName in const <String>[
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
  ]) {
    final file = File(p.join(fontsDir, fileName));
    if (!file.existsSync()) {
      throw StateError('Missing font file: ${file.path}');
    }
    final bytes = await file.readAsBytes();
    robotoLoader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await robotoLoader.load();

  final iconsFile = File(p.join(fontsDir, 'MaterialIcons-Regular.otf'));
  if (!iconsFile.existsSync()) {
    throw StateError('Missing icon font file: ${iconsFile.path}');
  }
  final iconBytes = await iconsFile.readAsBytes();
  final iconsLoader = FontLoader('MaterialIcons')
    ..addFont(Future<ByteData>.value(ByteData.sublistView(iconBytes)));
  await iconsLoader.load();
}

String? _findMaterialFontsDir() {
  const relativeFonts = 'bin/cache/artifacts/material_fonts';
  final candidates = <String>[
    p.join(Directory.current.path, '.fvm', 'flutter_sdk', relativeFonts),
    if (Platform.environment['FLUTTER_ROOT'] case final root?
        when root.isNotEmpty)
      p.join(root, relativeFonts),
  ];

  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 10; i++) {
    candidates.add(p.join(dir.path, relativeFonts));
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }

  for (final candidate in candidates) {
    if (Directory(candidate).existsSync()) {
      return candidate;
    }
  }
  return null;
}

Future<void> _waitForAppReady(
  WidgetTester tester, {
  required int expectedThumbnails,
}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );

    final spinners = find.byType(CircularProgressIndicator).evaluate().length;
    final thumbnailImages = find.descendant(
      of: find.byType(ExerciseThumbnailPreview),
      matching: find.byType(RawImage),
    );
    final imageCount = thumbnailImages.evaluate().length;
    final allImagesDecoded = imageCount == expectedThumbnails &&
        tester
            .renderObjectList<RenderImage>(thumbnailImages)
            .every((renderObj) => renderObj.image != null);

    if (spinners == 0 && allImagesDecoded) {
      await tester.pump();
      return;
    }
  }
  throw StateError('Timed out waiting for ExercisePlayerExampleApp to render');
}

Future<void> _captureBoundaryPng(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String outputPath,
) async {
  final boundary =
      boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw StateError('Failed to encode PNG for $outputPath');
      }
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  });
  final outFile = File(outputPath);
  outFile.parent.createSync(recursive: true);
  await tester.runAsync(() => outFile.writeAsBytes(bytes!, flush: true));
}

void main() {
  testWidgets(
    'captures README screenshots for desktop and showcase themes',
    timeout: Timeout.none,
    (tester) async {
      await tester.runAsync(_loadMaterialFonts);

      WidgetsApp.debugAllowBannerOverride = false;
      addTearDown(() => WidgetsApp.debugAllowBannerOverride = true);

      tester.view.physicalSize = _desktopSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: ExercisePlayerExampleApp(
            initialMode: ExampleDataMode.local,
            dataSourceFactory: (_) =>
                FileExerciseDataSource(Directory(_assetsDir)),
          ),
        ),
      );

      await _waitForAppReady(tester, expectedThumbnails: 3);

      // Advance slightly into the Barbell Bench Press movement for a dynamic pose.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      await _captureBoundaryPng(
        tester,
        boundaryKey,
        p.join(_screenshotsDir, 'example-desktop.png'),
      );

      // Switch to Slate Dark theme via the app bar palette menu.
      await tester.tap(find.byTooltip('Theme'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Slate Dark'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Select Dumbbell Curl and wait for scene + dark-themed thumbnails.
      await tester.tap(find.text('Dumbbell Curl'));
      await _waitForAppReady(tester, expectedThumbnails: 3);

      // Isolate Biceps on Slate Dark to highlight target muscle activation.
      await tester.tap(find.widgetWithText(ChoiceChip, 'Biceps'));
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      await _captureBoundaryPng(
        tester,
        boundaryKey,
        p.join(_screenshotsDir, 'example-showcase.png'),
      );
    },
  );

  test(
    'renders headless demo.gif for barbell-bench-press',
    timeout: Timeout.none,
    () async {
      final dataSource = FileExerciseDataSource(Directory(_assetsDir));
      final renderer = CanvasExerciseRenderer();
      final tempDir = Directory.systemTemp.createTempSync('ex3d_demo_frames_');
      ui.Image? skinImage;

      try {
        final catalog = await dataSource.loadCatalog();
        final exercise = catalog.firstWhere(
          (e) => e.id == 'barbell-bench-press',
        );
        final assets = await dataSource.loadScene(
          'barbell-bench-press',
          ExerciseSex.male,
        );
        skinImage = await SkinImageCache.shared.acquire(assets.skinBytes);

        final skin = SkinningEngine(clip: assets.clip, rig: assets.rig);
        final assembler = SceneAssembler(assets: assets, skin: skin);
        final camera = OrbitCamera();
        ScenePoseHelper.applyClipFraming(camera, assets.clip);
        final paintWeights = ScenePoseHelper.computeMusclePaintWeights(
          skin,
          exercise: exercise,
        );

        final size = Size.square(_gifSize.toDouble());
        for (var i = 0; i < _gifFrames; i++) {
          final frame = (i * skin.frames) ~/ _gifFrames;
          skin.pose(frame);
          assembler.updateTransforms(skin);

          final recorder = ui.PictureRecorder();
          var recorded = false;
          final ui.Picture picture;
          try {
            final canvas = Canvas(
              recorder,
              Rect.fromLTWH(0, 0, size.width, size.height),
            );
            renderer.render(
              canvas,
              size,
              RenderSceneData(
                skin: skin,
                camera: camera,
                equipment: assembler.instances,
                paintWeights: paintWeights,
                theme: ExerciseTheme.softBlue,
                accent: const Color(0xFFFF5A4E),
                isMistakeHighlight: false,
                skinImage: skinImage,
              ),
            );
            picture = recorder.endRecording();
            recorded = true;
          } finally {
            if (!recorded) {
              recorder.endRecording().dispose();
            }
          }

          final ui.Image rasterized;
          try {
            rasterized = await picture.toImage(_gifSize, _gifSize);
          } finally {
            picture.dispose();
          }

          final Uint8List pngBytes;
          try {
            final data = await rasterized.toByteData(
              format: ui.ImageByteFormat.png,
            );
            if (data == null) {
              throw StateError('Failed to encode GIF frame $i');
            }
            pngBytes = data.buffer.asUint8List(
              data.offsetInBytes,
              data.lengthInBytes,
            );
          } finally {
            rasterized.dispose();
          }

          final idx = i.toString().padLeft(3, '0');
          final frameFile = File(p.join(tempDir.path, 'frame_$idx.png'));
          await frameFile.writeAsBytes(pngBytes, flush: true);

          final sampleDir = Platform.environment['EXERCISE_DEMO_SAMPLE_DIR'];
          if (sampleDir != null && sampleDir.isNotEmpty) {
            if (i == 0) {
              await File(p.join(sampleDir, 'demo_frame_sample_0.png'))
                  .writeAsBytes(pngBytes, flush: true);
            } else if (i == _gifFrames ~/ 2) {
              await File(p.join(sampleDir, 'demo_frame_sample_mid.png'))
                  .writeAsBytes(pngBytes, flush: true);
            }
          }
        }

        Directory(_screenshotsDir).createSync(recursive: true);
        final gifPath = p.join(_screenshotsDir, 'demo.gif');
        final result = await Process.run(_resolveSwiftExecutable(), <String>[
          'tool/build_demo_gif.swift',
          tempDir.path,
          gifPath,
          '0.10',
        ]);
        if (result.exitCode != 0) {
          throw StateError(
            'build_demo_gif.swift failed (${result.exitCode}): ${result.stderr}',
          );
        }
      } finally {
        skinImage?.dispose();
        renderer.dispose();
        dataSource.dispose();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
    },
  );
}
