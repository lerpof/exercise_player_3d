import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/scene_assembler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/eval/animation_validator.dart';
import '../../tool/eval/contact_sheet_renderer.dart';
import '../../tool/eval/occlusion_validator.dart';
import '../test_helpers.dart';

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

Future<Uint8List> _buildGrayscalePng(int colorValue) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder, const ui.Rect.fromLTWH(0, 0, 4, 4)).drawRect(
    const ui.Rect.fromLTWH(0, 0, 4, 4),
    ui.Paint()..color = ui.Color(colorValue),
  );
  final picture = recorder.endRecording();
  final ui.Image image;
  try {
    image = await picture.toImage(4, 4);
  } finally {
    picture.dispose();
  }
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

({int totalPixels, int nonBgPixels, int brightPixels, int midtonePixels})
    _regionLuminanceStats({
  required Uint8List rgba,
  required int width,
  required int x0,
  required int y0,
  required int x1,
  required int y1,
  required int bgR,
  required int bgG,
  required int bgB,
}) {
  var nonBg = 0;
  var bright = 0;
  var midtone = 0;
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final i = (y * width + x) * 4;
      final r = rgba[i];
      final g = rgba[i + 1];
      final b = rgba[i + 2];
      final diffBg = (r - bgR).abs() + (g - bgG).abs() + (b - bgB).abs();
      if (diffBg > 24) {
        nonBg++;
        final lum = (r * 299 + g * 587 + b * 114) ~/ 1000;
        if (lum >= 180) {
          bright++;
        } else {
          midtone++;
        }
      }
    }
  }
  return (
    totalPixels: (x1 - x0) * (y1 - y0),
    nonBgPixels: nonBg,
    brightPixels: bright,
    midtonePixels: midtone,
  );
}

ExerciseSceneAssets _buildSyntheticAssets({
  bool includeEquipment = true,
  bool includeMistakeFlare = false,
  Uint8List? skinBytes,
}) {
  final synRig = buildSyntheticRig();
  final rig = RigParser.parse(headerJson: synRig.json, binary: synRig.bin);

  final equipment = <String, ExerciseEquipment>{};
  String? stationary;
  if (includeEquipment) {
    final synEq = buildSyntheticEquipment();
    equipment['bench'] =
        EquipmentParser.parse(headerJson: synEq.json, binary: synEq.bin);
    stationary = 'bench';
  }

  late Uint8List clipBytes;
  if (!includeMistakeFlare) {
    clipBytes = buildSyntheticClip(
      rigHash: synRig.sha256Hex,
      stationary: stationary,
    );
  } else {
    final depth = Float32List.fromList([0.0, 0.25, 0.5, 0.75]);
    final good = Float32List(2 * 2 * 12);
    final flare = Float32List(2 * 2 * 12);
    for (var pose = 0; pose < 2; pose++) {
      for (var j = 0; j < 2; j++) {
        final base = (pose * 2 + j) * 12;
        good[base + 0] = 1;
        good[base + 5] = 1;
        good[base + 10] = 1;
        good[base + 7] = pose * 0.4;

        flare[base + 0] = 1;
        flare[base + 5] = 1;
        flare[base + 10] = 1;
        flare[base + 3] = pose * 0.25;
        flare[base + 7] = pose * 0.3;
      }
    }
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
    addSection('flare', flare);
    addSection('faces', faces, align: 2);
    addSection('elbowsL', elbowsL, align: 2);
    addSection('elbowsR', elbowsR, align: 2);

    clipBytes = buildSyntheticTtf1(
      header: <String, Object?>{
        'rig': 'body-grip-male',
        'rigHash': synRig.sha256Hex,
        'fps': 30,
        'steps': [
          [0],
        ],
        'paths': {'good': 'good', 'flare': 'flare'},
        'counts': [0, 3],
        'colors': [0xBDC6C7, 0xFF5A4E],
        'camera': {
          'center': [0.0, 0.9, 0.0],
          'from': [0.0, 0.2, 1.0],
          'height': 2.0,
          'width': 2.0,
        },
        'guides': {
          'flare': {
            'center': [0.0, 0.8, 0.0],
            'from': [0.0, 0.2, 1.0],
            'height': 2.0,
            'width': 2.0,
            'radius': 2.0,
          },
        },
        'bounds': [
          [-1.0, 0.0, -1.0],
          [1.0, 2.0, 1.0],
        ],
        'shadows': [
          [0.0, 0.0, 0.2, 0.1],
        ],
        if (stationary != null) 'stationary': stationary,
        'layout': layout,
      },
      payload: builder.toBytes(),
    );
  }

  return ExerciseSceneAssets(
    clip: Ttf1Parser.parseClip(clipBytes),
    rig: rig,
    equipment: equipment,
    skinBytes: skinBytes ?? Uint8List(0),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pngMagic = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

  group('ContactSheetRenderer', () {
    test(
      'renders valid PNG with expected 2x2 dimensions and non-blank pixels',
      () async {
        final assets = _buildSyntheticAssets();
        const renderer = ContactSheetRenderer(
          tileWidth: 160,
          tileHeight: 160,
          captionHeight: 20,
        );
        final expected = renderer.sheetDimensions(hasHighlightFrame: false);

        final png = await renderer.render(
          assets: assets,
          exerciseId: 'synthetic-press',
          sex: ExerciseSex.male,
        );

        expect(png.length, greaterThan(8));
        expect(png.sublist(0, 8), equals(pngMagic));

        final decoded = await _decodePngRgba(png);
        expect(decoded.width, equals(expected.width));
        expect(decoded.height, equals(expected.height));

        // Verify multiple distinct RGBA colors beyond uniform backdrop.
        final distinctColors = <int>{};
        final rgba = decoded.rgba;
        for (var i = 0; i < rgba.length; i += 4) {
          final argb = (rgba[i + 3] << 24) |
              (rgba[i] << 16) |
              (rgba[i + 1] << 8) |
              rgba[i + 2];
          distinctColors.add(argb);
          if (distinctColors.length > 20) break;
        }
        expect(distinctColors.length, greaterThan(20));
      },
    );

    test(
      'active muscle highlight produces measurable pixel difference vs neutral',
      () async {
        final assets = _buildSyntheticAssets(includeEquipment: false);
        const renderer = ContactSheetRenderer(
          tileWidth: 160,
          tileHeight: 160,
          captionHeight: 20,
        );

        final highlightedPng = await renderer.render(
          assets: assets,
          exerciseId: 'synthetic-press',
          sex: ExerciseSex.male,
        );
        final neutralPng = await renderer.render(
          assets: assets,
          exerciseId: 'synthetic-press',
          sex: ExerciseSex.male,
          highlightMuscles: false,
        );

        final highlighted = await _decodePngRgba(highlightedPng);
        final neutral = await _decodePngRgba(neutralPng);
        expect(highlighted.rgba.length, equals(neutral.rgba.length));

        var changedPixels = 0;
        for (var i = 0; i < highlighted.rgba.length; i += 4) {
          if (highlighted.rgba[i] != neutral.rgba[i] ||
              highlighted.rgba[i + 1] != neutral.rgba[i + 1] ||
              highlighted.rgba[i + 2] != neutral.rgba[i + 2]) {
            changedPixels++;
          }
        }
        expect(changedPixels, greaterThan(50));
      },
    );

    test(
      'providing highlightFrame expands layout to 2x3 with expected dimensions',
      () async {
        final assets = _buildSyntheticAssets(includeMistakeFlare: true);
        const exercise = Exercise(
          id: 'synthetic-press',
          name: 'Synthetic Press',
          muscles: [ExerciseMuscle(name: 'Chest', share: 1)],
          mistakes: [
            ExerciseMistake(
              id: 'flare',
              region: 'elbows',
              label: 'Elbow flare',
            ),
          ],
          frames: 4,
          fps: 30,
        );
        const renderer = ContactSheetRenderer(
          tileWidth: 160,
          tileHeight: 160,
          captionHeight: 20,
        );
        final expected = renderer.sheetDimensions(hasHighlightFrame: true);

        final png = await renderer.render(
          assets: assets,
          exerciseId: exercise.id,
          sex: ExerciseSex.female,
          mode: 'flare',
          exercise: exercise,
          highlightFrame: 2,
          anomalySummary: 'edgeStretch 4.2x at frame 2',
        );

        expect(png.sublist(0, 8), equals(pngMagic));
        final decoded = await _decodePngRgba(png);
        expect(decoded.width, equals(expected.width));
        expect(decoded.height, equals(expected.height));
        expect(decoded.width, equals(320));
        expect(decoded.height, equals(480));

        // Tile 0 caption bar (0..160, 0..20) should render real anti-aliased glyphs,
        // not a blank bar or solid Ahem white blocks covering the whole text rect.
        final captionStats = _regionLuminanceStats(
          rgba: decoded.rgba,
          width: decoded.width,
          x0: 0,
          y0: 0,
          x1: 160,
          y1: 20,
          bgR: 0x1E,
          bgG: 0x24,
          bgB: 0x30,
        );
        expect(captionStats.brightPixels, greaterThan(5));
        expect(captionStats.midtonePixels, greaterThan(15));
        expect(
          captionStats.brightPixels / captionStats.totalPixels,
          lessThan(0.35),
        );

        // Bottom-right ANOMALY SUMMARY panel (160..320, 320..480) must be non-blank
        // with anti-aliased glyph contrast.
        final panelStats = _regionLuminanceStats(
          rgba: decoded.rgba,
          width: decoded.width,
          x0: 160,
          y0: 320,
          x1: 320,
          y1: 480,
          bgR: 0x1A,
          bgG: 0x1D,
          bgB: 0x26,
        );
        expect(panelStats.nonBgPixels, greaterThan(50));
        expect(panelStats.brightPixels, greaterThan(20));
        expect(panelStats.midtonePixels, greaterThan(40));
        expect(
          panelStats.brightPixels / panelStats.totalPixels,
          lessThan(0.35),
        );
      },
    );

    test(
      'decodes non-empty skinBytes and modulates rendered surface',
      () async {
        final darkSkinPng = await _buildGrayscalePng(0xFF404040);
        final withSkin = _buildSyntheticAssets(
          includeEquipment: false,
          skinBytes: darkSkinPng,
        );
        final withoutSkin = _buildSyntheticAssets(includeEquipment: false);
        const renderer = ContactSheetRenderer(
          tileWidth: 160,
          tileHeight: 160,
          captionHeight: 20,
        );

        final skinRender = await _decodePngRgba(
          await renderer.render(
            assets: withSkin,
            exerciseId: 'synthetic-press',
            sex: ExerciseSex.male,
          ),
        );
        final plainRender = await _decodePngRgba(
          await renderer.render(
            assets: withoutSkin,
            exerciseId: 'synthetic-press',
            sex: ExerciseSex.male,
          ),
        );

        var diffCount = 0;
        for (var i = 0; i < skinRender.rgba.length; i += 4) {
          if (skinRender.rgba[i] != plainRender.rgba[i] ||
              skinRender.rgba[i + 1] != plainRender.rgba[i + 1] ||
              skinRender.rgba[i + 2] != plainRender.rgba[i + 2]) {
            diffCount++;
          }
        }
        expect(diffCount, greaterThan(50));
      },
    );

    test(
      'highlightViewpoint and occlusionOverlay tint anomaly tile with red mask and rotate viewpoint',
      () async {
        final assets = _buildSyntheticAssets();
        const renderer = ContactSheetRenderer(
          tileWidth: 160,
          tileHeight: 160,
          captionHeight: 20,
        );

        // Synthetic 16x16 mask with the center 8x8 quadrant marked as bodyEquipment bleed.
        final mask = Uint8List(16 * 16);
        for (var y = 4; y < 12; y++) {
          for (var x = 4; x < 12; x++) {
            mask[y * 16 + x] = OcclusionFrameResult.maskBodyEquipment;
          }
        }
        final overlay = OcclusionFrameResult(
          width: 16,
          height: 16,
          viewpoint: OcclusionViewpoint.orbitPlus90,
          coveredPixels: 256,
          bodyEquipmentWrongPixels: 64,
          equipmentSelfWrongPixels: 0,
          maxBodyEquipmentDepthError: 0.1,
          maxEquipmentSelfDepthError: 0,
          mask: mask,
        );

        final defaultAnglePng = await renderer.render(
          assets: assets,
          exerciseId: 'synthetic-press',
          sex: ExerciseSex.male,
          highlightFrame: 1,
          anomalySummary: 'occlusion bleed',
        );
        final rotatedUnmaskedPng = await renderer.render(
          assets: assets,
          exerciseId: 'synthetic-press',
          sex: ExerciseSex.male,
          highlightFrame: 1,
          highlightViewpoint: OcclusionViewpoint.orbitPlus90,
          anomalySummary: 'occlusion bleed',
        );
        final rotatedMaskedPng = await renderer.render(
          assets: assets,
          exerciseId: 'synthetic-press',
          sex: ExerciseSex.male,
          highlightFrame: 1,
          highlightViewpoint: OcclusionViewpoint.orbitPlus90,
          occlusionOverlay: overlay,
          anomalySummary: 'occlusion bleed',
        );

        expect(rotatedMaskedPng.sublist(0, 8), equals(pngMagic));
        final defaultAngle = await _decodePngRgba(defaultAnglePng);
        final rotatedUnmasked = await _decodePngRgba(rotatedUnmaskedPng);
        final rotatedMasked = await _decodePngRgba(rotatedMaskedPng);

        expect(rotatedMasked.width, equals(320));
        expect(rotatedMasked.height, equals(480));

        // Tile 4 (bottom-left: x 0..160, y 320..480) differs when viewpoint changes.
        var viewpointSceneDiffs = 0;
        for (var y = 340; y < 480; y++) {
          for (var x = 0; x < 160; x++) {
            final i = (y * rotatedUnmasked.width + x) * 4;
            if (defaultAngle.rgba[i] != rotatedUnmasked.rgba[i] ||
                defaultAngle.rgba[i + 1] != rotatedUnmasked.rgba[i + 1] ||
                defaultAngle.rgba[i + 2] != rotatedUnmasked.rgba[i + 2]) {
              viewpointSceneDiffs++;
            }
          }
        }
        expect(viewpointSceneDiffs, greaterThan(50));

        // Red overlay tints the masked center quadrant of tile 4 without altering unmasked pixels.
        var redTintedPixels = 0;
        var unmaskedCornerDiffs = 0;
        for (var y = 340; y < 480; y++) {
          for (var x = 0; x < 160; x++) {
            final i = (y * rotatedMasked.width + x) * 4;
            final dr = rotatedMasked.rgba[i] - rotatedUnmasked.rgba[i];
            final dg = rotatedMasked.rgba[i + 1] - rotatedUnmasked.rgba[i + 1];
            final db = rotatedMasked.rgba[i + 2] - rotatedUnmasked.rgba[i + 2];
            if (dr != 0 || dg != 0 || db != 0) {
              // Masked pixels sit in center (x in [40..120), y in [375..445)).
              if (x < 30 || x > 130 || y < 365 || y > 455) {
                unmaskedCornerDiffs++;
              }
              if (dr >= 5 &&
                  dg < -30 &&
                  db < -30 &&
                  rotatedMasked.rgba[i] > rotatedMasked.rgba[i + 1] &&
                  rotatedMasked.rgba[i] > rotatedMasked.rgba[i + 2]) {
                redTintedPixels++;
              }
            }
          }
        }
        expect(unmaskedCornerDiffs, equals(0));
        expect(redTintedPixels, greaterThan(500));
      },
    );

    test(
      'aligns real OcclusionValidator mask pixels on non-square tile aspect ratio',
      () async {
        // Non-square 160x120 scene viewport (tileHeight=160, captionHeight=40).
        const renderer = ContactSheetRenderer(
          tileWidth: 160,
          tileHeight: 160,
          captionHeight: 40,
        );
        const sceneW = 160;
        const sceneH = 120;
        final assets = _buildOffCenterOcclusionAssets();
        final skin = SkinningEngine(clip: assets.clip, rig: assets.rig);
        final assembler = SceneAssembler(assets: assets, skin: skin);

        final validator = OcclusionValidator(
          rasterHeight: sceneH,
        );
        final overlay = validator.inspectFrame(
          skin: skin,
          assembler: assembler,
          frame: 0,
          targetKind: AnomalyKind.bodyEquipmentOcclusion,
        );
        expect(overlay.width, sceneW);
        expect(overlay.height, sceneH);
        expect(overlay.bodyEquipmentWrongPixels, greaterThan(50));

        // Compute exact bounding box of the real mask.
        var maskMinX = sceneW;
        var maskMaxX = -1;
        var maskMinY = sceneH;
        var maskMaxY = -1;
        for (var y = 0; y < sceneH; y++) {
          for (var x = 0; x < sceneW; x++) {
            if (overlay.mask[y * sceneW + x] !=
                OcclusionFrameResult.maskClean) {
              if (x < maskMinX) maskMinX = x;
              if (x > maskMaxX) maskMaxX = x;
              if (y < maskMinY) maskMinY = y;
              if (y > maskMaxY) maskMaxY = y;
            }
          }
        }
        // Triangle sits in upper-right quadrant, away from origin and lower-left.
        expect(maskMinX, greaterThan(sceneW ~/ 2));
        expect(maskMaxY, lessThan(sceneH ~/ 2));

        final unmasked = await _decodePngRgba(
          await renderer.render(
            assets: assets,
            exerciseId: 'off-center-occ',
            sex: ExerciseSex.male,
            highlightFrame: 0,
            highlightViewpoint: OcclusionViewpoint.defaultView,
            highlightMuscles: false,
          ),
        );
        final masked = await _decodePngRgba(
          await renderer.render(
            assets: assets,
            exerciseId: 'off-center-occ',
            sex: ExerciseSex.male,
            highlightFrame: 0,
            highlightViewpoint: OcclusionViewpoint.defaultView,
            occlusionOverlay: overlay,
            highlightMuscles: false,
          ),
        );

        // Tile 4 scene region is x in [0..160), y in [360..480).
        const tile4SceneTop = 2 * 160 + 40;
        var diffPixels = 0;
        var outsideMaskDiffs = 0;
        for (var y = 0; y < sceneH; y++) {
          for (var x = 0; x < sceneW; x++) {
            final i = ((tile4SceneTop + y) * masked.width + x) * 4;
            final changed = masked.rgba[i] != unmasked.rgba[i] ||
                masked.rgba[i + 1] != unmasked.rgba[i + 1] ||
                masked.rgba[i + 2] != unmasked.rgba[i + 2];
            if (changed) {
              diffPixels++;
              if (x < maskMinX ||
                  x > maskMaxX ||
                  y < maskMinY ||
                  y > maskMaxY) {
                outsideMaskDiffs++;
              }
            }
          }
        }
        expect(diffPixels, greaterThan(50));
        expect(outsideMaskDiffs, equals(0));
      },
    );

    test(
      'keeps base and defaultView anomaly tile aligned when header camera is null',
      () async {
        final assets = _buildOffCenterOcclusionAssets(includeCamera: false);
        const renderer = ContactSheetRenderer(
          tileWidth: 120,
          tileHeight: 120,
          captionHeight: 20,
        );
        final decoded = await _decodePngRgba(
          await renderer.render(
            assets: assets,
            exerciseId: 'no-cam',
            sex: ExerciseSex.male,
            highlightFrame: 0,
            highlightViewpoint: OcclusionViewpoint.defaultView,
            highlightMuscles: false,
          ),
        );

        // Tile 0 (frame 0) scene: x in [0..120), y in [20..120).
        // Tile 4 (frame 0 anomaly, defaultView) scene: x in [0..120), y in [260..360).
        // Exclude the 3px red anomaly border drawn along left/right/bottom edges.
        var diffs = 0;
        for (var y = 0; y < 97; y++) {
          for (var x = 3; x < 117; x++) {
            final i0 = ((20 + y) * decoded.width + x) * 4;
            final i4 = ((260 + y) * decoded.width + x) * 4;
            if (decoded.rgba[i0] != decoded.rgba[i4] ||
                decoded.rgba[i0 + 1] != decoded.rgba[i4 + 1] ||
                decoded.rgba[i0 + 2] != decoded.rgba[i4 + 2]) {
              diffs++;
            }
          }
        }
        expect(diffs, equals(0));
      },
    );
  });
}

ExerciseSceneAssets _buildOffCenterOcclusionAssets({
  bool includeCamera = true,
}) {
  final weld = Uint16List.fromList([0, 1, 2]);
  final uv = Uint16List.fromList([0, 0, 65535, 0, 32768, 65535]);
  final indices = Uint16List.fromList([0, 1, 2]);
  final spans = Uint8List.fromList([1, 1, 1]);
  final bones = Uint8List.fromList([0, 0, 0]);
  // Tilted body triangle in upper-right quadrant whose avgZ (-0.083) sorts
  // before equipment (z=0.0) while its lower apex (z=+0.25) sits in front.
  final bind = Float32List.fromList([
    0.14, 0.32, -0.25, 1.0, //
    0.30, 0.05, 0.25, 1.0, //
    0.46, 0.32, -0.25, 1.0, //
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
  final rig = RigParser.parse(
    headerJson: jsonEncode({
      'layout': rigLayout,
      'joints': ['pelvis'],
      'counts': [3],
      'colors': [0xBDC6C7],
    }),
    binary: rigBin,
  );

  // Flat equipment triangle in upper-right quadrant at z=0.0.
  final pos = Float32List.fromList([
    0.02, 0.02, 0.0, //
    0.58, 0.02, 0.0, //
    0.30, 0.50, 0.0, //
  ]);
  final nrm = Float32List.fromList([0, 0, 1, 0, 0, 1, 0, 0, 1]);
  final eqBuilder = BytesBuilder();
  final eqLayout = <String, List<int>>{};
  void addEq(String name, TypedData data, {int align = 4}) {
    final rem = eqBuilder.length % align;
    if (rem != 0) eqBuilder.add(Uint8List(align - rem));
    final off = eqBuilder.length;
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    eqBuilder.add(bytes);
    eqLayout[name] = [off, bytes.length];
  }

  addEq('positions', pos);
  addEq('normals', nrm);
  addEq('indices', indices, align: 2);
  final eq = EquipmentParser.parse(
    headerJson: jsonEncode({
      'layout': eqLayout,
      'counts': [3],
      'colors': [0xD4D4D4],
    }),
    binary: eqBuilder.toBytes(),
  );

  final depth = Float32List.fromList([0.0, 0.5]);
  final good = Float32List.fromList([
    1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, //
    1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, //
  ]);
  final faces = Uint16List.fromList([0]);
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
      'rig': 'occ-rig',
      'rigHash': rigHash,
      'fps': 30,
      'steps': [
        [0],
      ],
      'paths': {'good': 'good'},
      'counts': [3],
      'colors': [0xBDC6C7],
      if (includeCamera)
        'camera': {
          'center': [0.0, 0.0, 0.0],
          'from': [0.0, 0.0, 1.0],
          'height': 1.2,
          'width': 1.2,
        },
      'bounds': [
        [-1.0, -1.0, -1.0],
        [1.0, 1.0, 1.0],
      ],
      'stationary': 'eq',
      'layout': clipLayout,
    },
    payload: clipBuilder.toBytes(),
  );

  return ExerciseSceneAssets(
    clip: Ttf1Parser.parseClip(clipBytes),
    rig: rig,
    equipment: {'eq': eq},
    skinBytes: Uint8List(0),
  );
}
