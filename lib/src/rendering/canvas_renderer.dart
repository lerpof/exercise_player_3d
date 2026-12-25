import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:vector_math/vector_math_64.dart';

/// A single ordered triangle draw slice emitted by [CanvasExerciseRenderer].
@internal
class RenderDrawCall {
  /// Creates an immutable [RenderDrawCall].
  const RenderDrawCall({
    required this.isBody,
    required this.indices,
  });

  /// Whether this draw call renders body skin triangles (`true`) or solid
  /// equipment triangles (`false`).
  final bool isBody;

  /// Triangle vertex indices (3 per triangle) into `bodyXY` or `solidXY`.
  final Uint16List indices;
}

/// Snapshot of projected vertices, clip-space depths, equipment ownership, and
/// exact back-to-front draw calls emitted by [CanvasExerciseRenderer].
@internal
class RenderDrawOrder {
  /// Creates an immutable [RenderDrawOrder] snapshot.
  RenderDrawOrder({
    required this.bodyXY,
    required this.bodyDepth,
    required this.solidXY,
    required this.solidDepth,
    required this.solidVertexInstanceIds,
    required List<RenderDrawCall> drawCalls,
  }) : drawCalls = List<RenderDrawCall>.unmodifiable(drawCalls);

  /// Screen-space XY coordinates `(x, y)` per drawn body vertex.
  final Float32List bodyXY;

  /// Clip-space depth (`cw`) per drawn body vertex (mapped via `skin.weld`).
  final Float32List bodyDepth;

  /// Screen-space XY coordinates `(x, y)` per solid equipment vertex.
  final Float32List solidXY;

  /// Clip-space depth (`cw`) per solid equipment vertex.
  final Float32List solidDepth;

  /// Equipment instance index in `scene.equipment` for each solid vertex.
  final Int32List solidVertexInstanceIds;

  /// Ordered back-to-front triangle draw slices matching `Canvas.drawVertices`.
  final List<RenderDrawCall> drawCalls;
}

/// Pure Flutter [ExerciseRenderer] backed by `Canvas.drawVertices`, GPU-sampled
/// skin `ImageShader` modulation, per-vertex 3-lamp studio lighting with
/// precomputed sRGB transfer LUTs, 1024-bucket intra-layer sorting, 128-band
/// run-merged body/equipment interleaving, and per-run vertex compaction.
class CanvasExerciseRenderer extends ExerciseRenderer {
  /// Creates a [CanvasExerciseRenderer] grouping the 1024 sorted depth buckets
  /// into [interleaveBands] bands for body/equipment interleaving.
  CanvasExerciseRenderer({this.interleaveBands = 128}) {
    if (interleaveBands < 1 ||
        interleaveBands > _depthBuckets ||
        _depthBuckets % interleaveBands != 0) {
      throw ArgumentError.value(
        interleaveBands,
        'interleaveBands',
        'Must be in 1..$_depthBuckets and divide $_depthBuckets evenly',
      );
    }
  }

  static const int _depthBuckets = 1024;
  static const double _minDepthSpan = 1e-4;

  /// Number of depth bands used to interleave body and solid equipment runs.
  final int interleaveBands;

  static final Float64List _srgbToLinearLut = _buildSrgbToLinearLut();
  static final Uint8List _linearToSrgbLut = _buildLinearToSrgbLut();

  /// Converts an 8-bit sRGB channel `[0..255]` to linear light via precomputed LUT.
  @internal
  static double srgbByteToLinear(int channel) =>
      _srgbToLinearLut[channel.clamp(0, 255)];

  /// Converts a linear light channel in `[0.0, 1.0]` to an 8-bit sRGB byte via LUT.
  @internal
  static int linearToSrgbByte(double linear) {
    if (!(linear > 0.0)) return 0;
    if (linear >= 1.0) return 255;
    return _linearToSrgbLut[(linear * 4095.0 + 0.5).toInt()];
  }

  // Normalized light directions matching reference Shaders.kt
  static final Vector3 _lKey = Vector3(-2.5, 5, 3.5)..normalize();
  static final Vector3 _lRim = Vector3(2, 2, -3)..normalize();
  static final Vector3 _lFill = Vector3(1, 0, 2)..normalize();

  // Reusable per-frame typed buffers (avoid per-frame GC allocations).
  Float32List _skinScreenXY = Float32List(0);
  Float32List _skinDepth = Float32List(0);
  Int32List _skinColors = Int32List(0);

  Float32List _bodyXY = Float32List(0);
  Float32List _bodyUV = Float32List(0);
  Int32List _bodyColors = Int32List(0);
  int _cachedUvRigCount = -1;
  int _cachedUvImgW = -1;
  int _cachedUvImgH = -1;

  Float32List _solidXY = Float32List(0);
  Float32List _solidDepth = Float32List(0);
  Int32List _solidColors = Int32List(0);
  Int32List _solidInstanceIds = Int32List(0);
  int _solidVertCount = 0;

  // Depth bucket tables and run-merged draw slices for body & solid triangles.
  final Int32List _bodyBucketCounts = Int32List(_depthBuckets);
  final Int32List _bodyBucketOffsets = Int32List(_depthBuckets);
  final Int32List _bodyCursor = Int32List(_depthBuckets);
  final Int32List _solidBucketCounts = Int32List(_depthBuckets);
  final Int32List _solidBucketOffsets = Int32List(_depthBuckets);
  final Int32List _solidCursor = Int32List(_depthBuckets);
  final Int32List _drawRuns = Int32List(_depthBuckets * 2 * 3);
  int _drawRunCount = 0;
  double _frameMinZ = 0;
  double _frameMaxZ = 0;

  Int32List _solidVertColorScratch = Int32List(0);

  Uint16List _bodyTriBuckets = Uint16List(0);
  Uint16List _bodySortedIdx = Uint16List(0);

  Uint16List _solidAllIdx = Uint16List(0);
  Uint16List _solidTriBuckets = Uint16List(0);
  Uint16List _solidSortedIdx = Uint16List(0);

  // Reusable per-run vertex compaction scratch buffers and stamp/remap tables.
  Float32List _compactXY = Float32List(0);
  Float32List _compactUV = Float32List(0);
  Int32List _compactColors = Int32List(0);
  Uint16List _compactIdx = Uint16List(0);
  Int32List _bodyCompactStamp = Int32List(0);
  Int32List _bodyCompactRemap = Int32List(0);
  Int32List _solidCompactStamp = Int32List(0);
  Int32List _solidCompactRemap = Int32List(0);
  int _compactStamp = 0;

  ui.Image? _cachedShaderImage;
  ui.ImageShader? _cachedShader;

  /// Active cached skin [ui.ImageShader], exposed for disposal testing.
  @visibleForTesting
  ui.ImageShader? get debugCachedShader => _cachedShader;

  @override
  void dispose() {
    _cachedShader?.dispose();
    _cachedShader = null;
    _cachedShaderImage = null;
    super.dispose();
  }

  @override
  void render(Canvas canvas, Size size, RenderSceneData scene) {
    if (size.width <= 0 || size.height <= 0) return;

    _drawBackdrop(canvas, size, scene);

    final ratio = size.height / size.width;
    final vp = scene.camera.viewProjectionMatrix(ratio);
    final m = vp.storage;
    final halfW = size.width * 0.5;
    final halfH = size.height * 0.5;

    if (scene.skin.clip.header.water == null &&
        scene.skin.clip.header.shadows.isNotEmpty) {
      _drawShadows(canvas, size, scene, m, halfW, halfH);
    }

    _prepareScene(
      scene,
      m,
      halfW,
      halfH,
      computeLighting: true,
      collectInstanceIds: false,
    );

    final skinPaint = _buildSkinPaint(scene.skinImage);
    final solidPaint = Paint();
    final hasSkinImage = scene.skinImage != null;
    final skinBlend = hasSkinImage ? BlendMode.modulate : BlendMode.dst;
    final skinUv = hasSkinImage ? _bodyUV : null;
    final drawnVerts = scene.skin.rig.drawnVertexCount;

    if (_bodyCompactStamp.length < drawnVerts) {
      _bodyCompactStamp = Int32List(drawnVerts);
      _bodyCompactRemap = Int32List(drawnVerts);
    }
    if (_solidCompactStamp.length < _solidVertCount) {
      _solidCompactStamp = Int32List(_solidVertCount);
      _solidCompactRemap = Int32List(_solidVertCount);
    }

    for (var r = 0; r < _drawRunCount; r++) {
      final base = r * 3;
      final isBody = _drawRuns[base] != 0;
      final start = _drawRuns[base + 1] * 3;
      final end = _drawRuns[base + 2] * 3;
      final idxCount = end - start;
      if (idxCount <= 0) continue;

      final outVerts = isBody
          ? _compactRun(
              srcIdx: _bodySortedIdx,
              start: start,
              idxCount: idxCount,
              srcXY: _bodyXY,
              srcColors: _bodyColors,
              srcUV: skinUv,
              srcVertCount: drawnVerts,
              stampTable: _bodyCompactStamp,
              remapTable: _bodyCompactRemap,
            )
          : _compactRun(
              srcIdx: _solidSortedIdx,
              start: start,
              idxCount: idxCount,
              srcXY: _solidXY,
              srcColors: _solidColors,
              srcUV: null,
              srcVertCount: _solidVertCount,
              stampTable: _solidCompactStamp,
              remapTable: _solidCompactRemap,
            );

      final verts = ui.Vertices.raw(
        ui.VertexMode.triangles,
        Float32List.sublistView(_compactXY, 0, outVerts * 2),
        textureCoordinates: isBody && hasSkinImage
            ? Float32List.sublistView(_compactUV, 0, outVerts * 2)
            : null,
        colors: Int32List.sublistView(_compactColors, 0, outVerts),
        indices: Uint16List.sublistView(_compactIdx, 0, idxCount),
      );
      try {
        canvas.drawVertices(
          verts,
          isBody ? skinBlend : BlendMode.dst,
          isBody ? skinPaint : solidPaint,
        );
      } finally {
        verts.dispose();
      }
    }

    final waterY = scene.skin.clip.header.water;
    if (waterY != null) {
      _drawWater(canvas, waterY, m, halfW, halfH);
    }
  }

  /// Computes projected vertices, clip-space depths, equipment instance IDs,
  /// and exact back-to-front draw calls for [scene] within [size] without
  /// issuing canvas draw commands.
  @internal
  RenderDrawOrder inspectDrawOrder(Size size, RenderSceneData scene) {
    if (size.width <= 0 || size.height <= 0) {
      return RenderDrawOrder(
        bodyXY: Float32List(0),
        bodyDepth: Float32List(0),
        solidXY: Float32List(0),
        solidDepth: Float32List(0),
        solidVertexInstanceIds: Int32List(0),
        drawCalls: const <RenderDrawCall>[],
      );
    }

    final ratio = size.height / size.width;
    final vp = scene.camera.viewProjectionMatrix(ratio);
    final m = vp.storage;
    final halfW = size.width * 0.5;
    final halfH = size.height * 0.5;

    _prepareScene(
      scene,
      m,
      halfW,
      halfH,
      computeLighting: false,
      collectInstanceIds: true,
    );

    final drawnVerts = scene.skin.rig.drawnVertexCount;
    final bodyXY = Float32List(drawnVerts * 2)
      ..setRange(0, drawnVerts * 2, _bodyXY);
    final bodyDepth = Float32List(drawnVerts);
    final weld = scene.skin.weld;
    for (var dv = 0; dv < drawnVerts; dv++) {
      bodyDepth[dv] = _skinDepth[weld[dv]];
    }

    final solidVerts = _solidVertCount;
    final solidXY = solidVerts == 0
        ? Float32List(0)
        : (Float32List(solidVerts * 2)..setRange(0, solidVerts * 2, _solidXY));
    final solidDepth = solidVerts == 0
        ? Float32List(0)
        : (Float32List(solidVerts)..setRange(0, solidVerts, _solidDepth));
    final solidInstanceIds = solidVerts == 0
        ? Int32List(0)
        : (Int32List(solidVerts)..setRange(0, solidVerts, _solidInstanceIds));

    final drawCalls = <RenderDrawCall>[];
    for (var r = 0; r < _drawRunCount; r++) {
      final base = r * 3;
      final isBody = _drawRuns[base] != 0;
      final start = _drawRuns[base + 1] * 3;
      final end = _drawRuns[base + 2] * 3;
      final len = end - start;
      final sortedIdx = isBody ? _bodySortedIdx : _solidSortedIdx;
      drawCalls.add(
        RenderDrawCall(
          isBody: isBody,
          indices: Uint16List(len)..setRange(0, len, sortedIdx, start),
        ),
      );
    }

    return RenderDrawOrder(
      bodyXY: bodyXY,
      bodyDepth: bodyDepth,
      solidXY: solidXY,
      solidDepth: solidDepth,
      solidVertexInstanceIds: solidInstanceIds,
      drawCalls: drawCalls,
    );
  }

  void _prepareScene(
    RenderSceneData scene,
    Float64List m,
    double halfW,
    double halfH, {
    required bool computeLighting,
    required bool collectInstanceIds,
  }) {
    _frameMinZ = double.infinity;
    _frameMaxZ = double.negativeInfinity;

    _projectBody(
      scene,
      m,
      halfW,
      halfH,
      computeLighting: computeLighting,
    );
    final solidTriCount = _projectSolids(
      scene,
      m,
      halfW,
      halfH,
      computeLighting: computeLighting,
      collectInstanceIds: collectInstanceIds,
    );

    var minZ = _frameMinZ;
    var maxZ = _frameMaxZ;
    if (!minZ.isFinite || !maxZ.isFinite) {
      minZ = 0.0;
      maxZ = _minDepthSpan;
    } else if (maxZ - minZ < _minDepthSpan) {
      maxZ = minZ + _minDepthSpan;
    }
    final invZRange = (_depthBuckets - 1) / (maxZ - minZ);

    _sortBodyTriangles(scene.skin, minZ, invZRange);
    if (solidTriCount > 0) {
      _sortSolidTriangles(solidTriCount, minZ, invZRange);
    }
    _buildDrawRuns(hasSolids: solidTriCount > 0);
  }

  int _compactRun({
    required Uint16List srcIdx,
    required int start,
    required int idxCount,
    required Float32List srcXY,
    required Int32List srcColors,
    required Float32List? srcUV,
    required int srcVertCount,
    required Int32List stampTable,
    required Int32List remapTable,
  }) {
    if (_compactIdx.length < idxCount) {
      _compactIdx = Uint16List(idxCount);
    }
    final maxVerts = math.min(idxCount, srcVertCount);
    if (_compactXY.length < maxVerts * 2) {
      _compactXY = Float32List(maxVerts * 2);
    }
    if (_compactColors.length < maxVerts) {
      _compactColors = Int32List(maxVerts);
    }
    if (srcUV != null && _compactUV.length < maxVerts * 2) {
      _compactUV = Float32List(maxVerts * 2);
    }

    if (_compactStamp >= 0x7FFFFFFF) {
      // Clear both stamp tables together since _compactStamp is shared across layers.
      _bodyCompactStamp.fillRange(0, _bodyCompactStamp.length, 0);
      _solidCompactStamp.fillRange(0, _solidCompactStamp.length, 0);
      _compactStamp = 0;
    }
    final stamp = ++_compactStamp;

    final compactXY = _compactXY;
    final compactUV = _compactUV;
    final compactColors = _compactColors;
    final compactIdx = _compactIdx;

    var outVerts = 0;
    for (var i = 0; i < idxCount; i++) {
      final v = srcIdx[start + i];
      int mapped;
      if (stampTable[v] == stamp) {
        mapped = remapTable[v];
      } else {
        stampTable[v] = stamp;
        mapped = outVerts++;
        remapTable[v] = mapped;
        final m2 = mapped * 2;
        final v2 = v * 2;
        compactXY[m2] = srcXY[v2];
        compactXY[m2 + 1] = srcXY[v2 + 1];
        compactColors[mapped] = srcColors[v];
        if (srcUV != null) {
          compactUV[m2] = srcUV[v2];
          compactUV[m2 + 1] = srcUV[v2 + 1];
        }
      }
      compactIdx[i] = mapped;
    }
    return outVerts;
  }

  void _buildDrawRuns({required bool hasSolids}) {
    var runCount = 0;
    var hasRun = false;
    var runIsBody = false;
    var runStart = 0;
    var runEnd = 0;
    final bandSize = _depthBuckets ~/ interleaveBands;

    for (var band = interleaveBands - 1; band >= 0; band--) {
      final bEnd = band * bandSize;
      final bStart = bEnd + bandSize - 1;

      final bodyStart = _bodyBucketOffsets[bStart];
      final bodyEnd = _bodyBucketOffsets[bEnd] + _bodyBucketCounts[bEnd];
      if (bodyEnd > bodyStart) {
        if (hasRun && runIsBody) {
          runEnd = bodyEnd;
        } else {
          if (hasRun) {
            runCount = _writeRun(runCount, runIsBody, runStart, runEnd);
          }
          hasRun = true;
          runIsBody = true;
          runStart = bodyStart;
          runEnd = bodyEnd;
        }
      }

      if (hasSolids) {
        final solidStart = _solidBucketOffsets[bStart];
        final solidEnd = _solidBucketOffsets[bEnd] + _solidBucketCounts[bEnd];
        if (solidEnd > solidStart) {
          if (hasRun && !runIsBody) {
            runEnd = solidEnd;
          } else {
            if (hasRun) {
              runCount = _writeRun(runCount, runIsBody, runStart, runEnd);
            }
            hasRun = true;
            runIsBody = false;
            runStart = solidStart;
            runEnd = solidEnd;
          }
        }
      }
    }

    if (hasRun) {
      runCount = _writeRun(runCount, runIsBody, runStart, runEnd);
    }
    _drawRunCount = runCount;
  }

  int _writeRun(int runCount, bool isBody, int start, int end) {
    final base = runCount * 3;
    _drawRuns[base] = isBody ? 1 : 0;
    _drawRuns[base + 1] = start;
    _drawRuns[base + 2] = end;
    return runCount + 1;
  }

  static int _depthToBucket(double avgZ, double minZ, double invZRange) {
    if (!avgZ.isFinite || avgZ <= 0.0) return -1;
    final scaled = (avgZ - minZ) * invZRange;
    if (!scaled.isFinite) return avgZ <= minZ ? 0 : _depthBuckets - 1;
    if (scaled <= 0.0) return 0;
    if (scaled >= _depthBuckets - 1) return _depthBuckets - 1;
    return scaled.toInt();
  }

  void _drawBackdrop(Canvas canvas, Size size, RenderSceneData scene) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..shader = ui.Gradient.radial(
        Offset(size.width * 0.5, size.height * 0.48),
        math.max(size.width, size.height) * 0.72,
        [scene.theme.halo, scene.theme.middle, scene.theme.edge],
        const [0.0, 0.62, 1.0],
      );
    canvas.drawRect(rect, paint);
  }

  void _drawShadows(
    Canvas canvas,
    Size size,
    RenderSceneData scene,
    Float64List m,
    double halfW,
    double halfH,
  ) {
    final baseColor = scene.theme.shadowColor;
    for (final s in scene.skin.clip.header.shadows) {
      final center = _project(s.x, 0, s.z, m, halfW, halfH);
      if (center == null) continue;
      final edgeX = _project(s.x + s.radius, 0, s.z, m, halfW, halfH);
      final edgeZ = _project(s.x, 0, s.z + s.radius, m, halfW, halfH);
      if (edgeX == null || edgeZ == null) continue;

      final rx = (edgeX - center).distance;
      final rz = (edgeZ - center).distance;
      final radius = math.max(rx, rz);
      if (radius < 1.0) continue;

      final paint = Paint()
        ..shader = ui.Gradient.radial(
          center,
          radius,
          [
            baseColor.withValues(alpha: (s.opacity * 2.2).clamp(0.0, 0.55)),
            baseColor.withValues(alpha: 0),
          ],
        );
      canvas.drawOval(
        Rect.fromCenter(
          center: center,
          width: radius * 2,
          height: math.max(2, math.min(rx, rz) * 2),
        ),
        paint,
      );
    }
  }

  void _drawWater(
    Canvas canvas,
    double y,
    Float64List m,
    double halfW,
    double halfH,
  ) {
    final p0 = _project(-0.8, y, -1.65, m, halfW, halfH);
    final p1 = _project(0.8, y, -1.65, m, halfW, halfH);
    final p2 = _project(0.8, y, 1.65, m, halfW, halfH);
    final p3 = _project(-0.8, y, 1.65, m, halfW, halfH);
    if (p0 == null || p1 == null || p2 == null || p3 == null) return;
    final path = Path()
      ..moveTo(p0.dx, p0.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p3.dx, p3.dy)
      ..close();
    canvas.drawPath(
      path,
      Paint()..color = const Color.fromRGBO(74, 163, 217, 0.32),
    );
  }

  void _projectBody(
    RenderSceneData scene,
    Float64List m,
    double halfW,
    double halfH, {
    required bool computeLighting,
  }) {
    final skin = scene.skin;
    final rig = skin.rig;
    final skinVerts = rig.skinVertexCount;
    final drawnVerts = rig.drawnVertexCount;
    final triCount = skin.indices.length ~/ 3;

    if (_skinScreenXY.length < skinVerts * 2) {
      _skinScreenXY = Float32List(skinVerts * 2);
      _skinDepth = Float32List(skinVerts);
    }
    if (computeLighting && _skinColors.length < skinVerts) {
      _skinColors = Int32List(skinVerts);
    }
    if (_bodyXY.length < drawnVerts * 2) {
      _bodyXY = Float32List(drawnVerts * 2);
    }
    if (computeLighting && _bodyUV.length < drawnVerts * 2) {
      _bodyUV = Float32List(drawnVerts * 2);
      _bodyColors = Int32List(drawnVerts);
    }
    if (_bodyTriBuckets.length < triCount) {
      _bodyTriBuckets = Uint16List(triCount);
      _bodySortedIdx = Uint16List(triCount * 3);
    }

    var baseR = 0.0;
    var baseG = 0.0;
    var baseB = 0.0;
    var accR = 0.0;
    var accG = 0.0;
    var accB = 0.0;
    var rimR = 0.0;
    var rimG = 0.0;
    var rimB = 0.0;
    var eyeX = 0.0;
    var eyeY = 0.0;
    var eyeZ = 0.0;
    const paintGain = 1.0;
    final paintMost = scene.isMistakeHighlight ? 0.88 : 0.8;

    if (computeLighting) {
      // Cache pixel-space UV coordinates whenever rig or skin image size changes.
      final img = scene.skinImage;
      final imgW = img?.width ?? 1;
      final imgH = img?.height ?? 1;
      if (_cachedUvRigCount != drawnVerts ||
          _cachedUvImgW != imgW ||
          _cachedUvImgH != imgH) {
        final rawUv = rig.uv;
        final sx = imgW / 65535.0;
        final sy = imgH / 65535.0;
        for (var i = 0; i < drawnVerts; i++) {
          _bodyUV[i * 2] = rawUv[i * 2] * sx;
          _bodyUV[i * 2 + 1] = rawUv[i * 2 + 1] * sy;
        }
        _cachedUvRigCount = drawnVerts;
        _cachedUvImgW = imgW;
        _cachedUvImgH = imgH;
      }

      // Extract base body color & accent color in linear space.
      final baseHex = scene.theme.bodyBaseColor?.toARGB32() ??
          (skin.clip.header.colors.isNotEmpty
              ? (0xFF000000 | skin.clip.header.colors[0])
              : 0xFFBDC6C7);
      baseR = _srgbToLinearLut[(baseHex >> 16) & 0xFF];
      baseG = _srgbToLinearLut[(baseHex >> 8) & 0xFF];
      baseB = _srgbToLinearLut[baseHex & 0xFF];

      final accentArgb = scene.accent.toARGB32();
      accR = _srgbToLinearLut[(accentArgb >> 16) & 0xFF];
      accG = _srgbToLinearLut[(accentArgb >> 8) & 0xFF];
      accB = _srgbToLinearLut[accentArgb & 0xFF];

      final rimArgb = scene.theme.rimLight.toARGB32();
      rimR = _srgbToLinearLut[(rimArgb >> 16) & 0xFF] * 1.7;
      rimG = _srgbToLinearLut[(rimArgb >> 8) & 0xFF] * 1.7;
      rimB = _srgbToLinearLut[rimArgb & 0xFF] * 1.7;

      final eye = scene.camera.eye;
      eyeX = eye.x;
      eyeY = eye.y;
      eyeZ = eye.z;
    }

    final pts = skin.points;
    final nrms = skin.normals;
    final paints = scene.paintWeights;

    // Project and light each seamless skin vertex once (~22k instead of ~41k).
    for (var v = 0; v < skinVerts; v++) {
      final v3 = v * 3;
      final px = pts[v3];
      final py = pts[v3 + 1];
      final pz = pts[v3 + 2];

      final cw = m[3] * px + m[7] * py + m[11] * pz + m[15];
      final invW = cw.abs() > 1e-6 ? 1.0 / cw : 1.0;
      final cx = (m[0] * px + m[4] * py + m[8] * pz + m[12]) * invW;
      final cy = (m[1] * px + m[5] * py + m[9] * pz + m[13]) * invW;

      _skinScreenXY[v * 2] = (cx * 0.5 + 0.5) * halfW * 2.0;
      _skinScreenXY[v * 2 + 1] = (0.5 - cy * 0.5) * halfH * 2.0;
      _skinDepth[v] = cw;
      if (cw.isFinite && cw > 0.0) {
        if (cw < _frameMinZ) _frameMinZ = cw;
        if (cw > _frameMaxZ) _frameMaxZ = cw;
      }

      if (computeLighting) {
        // Base color mixed with muscle/mistake paint
        final rawP =
            v < paints.length ? (paints[v] * paintGain).clamp(0.0, 1.0) : 0.0;
        final mixT = paintMost * rawP * rawP * (3.0 - 2.0 * rawP);
        final cr = baseR + (accR - baseR) * mixT;
        final cg = baseG + (accG - baseG) * mixT;
        final cb = baseB + (accB - baseB) * mixT;

        _skinColors[v] = _shadeVertex(
          px,
          py,
          pz,
          nrms[v3],
          nrms[v3 + 1],
          nrms[v3 + 2],
          eyeX,
          eyeY,
          eyeZ,
          cr,
          cg,
          cb,
          rimR,
          rimG,
          rimB,
        );
      }
    }

    // Scatter projected XY & colors to drawn vertices via weld.
    final weld = skin.weld;
    for (var dv = 0; dv < drawnVerts; dv++) {
      final sv = weld[dv];
      _bodyXY[dv * 2] = _skinScreenXY[sv * 2];
      _bodyXY[dv * 2 + 1] = _skinScreenXY[sv * 2 + 1];
      if (computeLighting) {
        _bodyColors[dv] = _skinColors[sv];
      }
    }
  }

  void _sortBodyTriangles(
    SkinningEngine skin,
    double minZ,
    double invZRange,
  ) {
    // Backface cull + 1024-bucket counting depth sort.
    _bodyBucketCounts.fillRange(0, _depthBuckets, 0);
    final idx = skin.indices;
    final tris = skin.triangles;
    final triCount = idx.length ~/ 3;

    for (var t = 0; t < triCount; t++) {
      final t3 = t * 3;
      final s0 = tris[t3];
      final s1 = tris[t3 + 1];
      final s2 = tris[t3 + 2];

      final x0 = _skinScreenXY[s0 * 2];
      final y0 = _skinScreenXY[s0 * 2 + 1];
      final x1 = _skinScreenXY[s1 * 2];
      final y1 = _skinScreenXY[s1 * 2 + 1];
      final x2 = _skinScreenXY[s2 * 2];
      final y2 = _skinScreenXY[s2 * 2 + 1];

      // Screen-space signed area (Y points down -> front-facing CCW in 3D is < 0).
      if (!((x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0) < 0)) {
        _bodyTriBuckets[t] = 0xFFFF;
        continue;
      }

      final avgZ =
          (_skinDepth[s0] + _skinDepth[s1] + _skinDepth[s2]) * (1.0 / 3.0);
      final bucket = _depthToBucket(avgZ, minZ, invZRange);
      if (bucket < 0) {
        _bodyTriBuckets[t] = 0xFFFF;
        continue;
      }
      _bodyTriBuckets[t] = bucket;
      _bodyBucketCounts[bucket]++;
    }

    var acc = 0;
    for (var b = _depthBuckets - 1; b >= 0; b--) {
      _bodyBucketOffsets[b] = acc;
      acc += _bodyBucketCounts[b];
    }

    _bodyCursor.setRange(0, _depthBuckets, _bodyBucketOffsets);
    for (var t = 0; t < triCount; t++) {
      final bucket = _bodyTriBuckets[t];
      if (bucket == 0xFFFF) continue;
      final dst = _bodyCursor[bucket]++ * 3;
      final t3 = t * 3;
      _bodySortedIdx[dst] = idx[t3];
      _bodySortedIdx[dst + 1] = idx[t3 + 1];
      _bodySortedIdx[dst + 2] = idx[t3 + 2];
    }
  }

  int _projectSolids(
    RenderSceneData scene,
    Float64List m,
    double halfW,
    double halfH, {
    required bool computeLighting,
    required bool collectInstanceIds,
  }) {
    var totalVerts = 0;
    var totalTris = 0;
    for (final inst in scene.equipment) {
      if (!inst.transform.visible) continue;
      final vc = inst.mesh.vertexCount;
      if (totalVerts + vc > 65535) break;
      totalVerts += vc;
      totalTris += inst.mesh.triangleCount;
    }
    if (totalTris == 0) {
      _solidVertCount = 0;
      return 0;
    }

    if (_solidXY.length < totalVerts * 2) {
      _solidXY = Float32List(totalVerts * 2);
      _solidDepth = Float32List(totalVerts);
    }
    if (computeLighting && _solidColors.length < totalVerts) {
      _solidColors = Int32List(totalVerts);
    }
    if (_solidAllIdx.length < totalTris * 3) {
      _solidAllIdx = Uint16List(totalTris * 3);
      _solidTriBuckets = Uint16List(totalTris);
      _solidSortedIdx = Uint16List(totalTris * 3);
    }
    if (collectInstanceIds && _solidInstanceIds.length < totalVerts) {
      _solidInstanceIds = Int32List(totalVerts);
    }

    var rimR = 0.0;
    var rimG = 0.0;
    var rimB = 0.0;
    var eyeX = 0.0;
    var eyeY = 0.0;
    var eyeZ = 0.0;
    if (computeLighting) {
      final rimArgb = scene.theme.rimLight.toARGB32();
      rimR = _srgbToLinearLut[(rimArgb >> 16) & 0xFF] * 1.7;
      rimG = _srgbToLinearLut[(rimArgb >> 8) & 0xFF] * 1.7;
      rimB = _srgbToLinearLut[rimArgb & 0xFF] * 1.7;

      final eye = scene.camera.eye;
      eyeX = eye.x;
      eyeY = eye.y;
      eyeZ = eye.z;
    }

    var vertBase = 0;
    var triBase = 0;

    for (var instIdx = 0; instIdx < scene.equipment.length; instIdx++) {
      final inst = scene.equipment[instIdx];
      if (!inst.transform.visible) continue;
      final mesh = inst.mesh;
      final vc = mesh.vertexCount;
      if (vertBase + vc > 65535) break;

      final tr = inst.transform;
      final pos = mesh.positions;
      final nrm = mesh.normals;
      final idx = mesh.indices;

      final qx = tr.rotation.x;
      final qy = tr.rotation.y;
      final qz = tr.rotation.z;
      final qw = tr.rotation.w;
      final sx = tr.scale.x;
      final sy = tr.scale.y;
      final sz = tr.scale.z;
      final invSx = sx.abs() > 1e-6 ? 1.0 / sx : 1.0;
      final invSy = sy.abs() > 1e-6 ? 1.0 / sy : 1.0;
      final invSz = sz.abs() > 1e-6 ? 1.0 / sz : 1.0;
      final tx = tr.position.x;
      final ty = tr.position.y;
      final tz = tr.position.z;

      Int32List? vertColor;
      if (computeLighting) {
        final counts = mesh.header.counts;
        final colors = mesh.header.colors;
        // Map each vertex to its material group's color (last writer wins on shared verts).
        if (_solidVertColorScratch.length < vc) {
          _solidVertColorScratch = Int32List(vc);
        }
        _solidVertColorScratch.fillRange(0, vc, 0);
        vertColor = _solidVertColorScratch;
        var groupStart = 0;
        for (var g = 0; g < counts.length; g++) {
          final col = g < colors.length ? colors[g] : 0xCCCCCC;
          final groupEnd = math.min(groupStart + counts[g], idx.length);
          for (var i = groupStart; i < groupEnd; i++) {
            vertColor[idx[i]] = col;
          }
          groupStart = groupEnd;
        }
      }

      for (var v = 0; v < vc; v++) {
        final v3 = v * 3;
        final lx = pos[v3] * sx;
        final ly = pos[v3 + 1] * sy;
        final lz = pos[v3 + 2] * sz;

        // Rotate local position by q: p + 2 * cross(q.xyz, cross(q.xyz, p) + qw * p)
        final rx = qy * lz - qz * ly + qw * lx;
        final ry = qz * lx - qx * lz + qw * ly;
        final rz = qx * ly - qy * lx + qw * lz;
        final wx = lx + 2.0 * (qy * rz - qz * ry) + tx;
        final wy = ly + 2.0 * (qz * rx - qx * rz) + ty;
        final wz = lz + 2.0 * (qx * ry - qy * rx) + tz;

        final cw = m[3] * wx + m[7] * wy + m[11] * wz + m[15];
        final invW = cw.abs() > 1e-6 ? 1.0 / cw : 1.0;
        final cx = (m[0] * wx + m[4] * wy + m[8] * wz + m[12]) * invW;
        final cy = (m[1] * wx + m[5] * wy + m[9] * wz + m[13]) * invW;

        final gv = vertBase + v;
        _solidXY[gv * 2] = (cx * 0.5 + 0.5) * halfW * 2.0;
        _solidXY[gv * 2 + 1] = (0.5 - cy * 0.5) * halfH * 2.0;
        _solidDepth[gv] = cw;
        if (cw.isFinite && cw > 0.0) {
          if (cw < _frameMinZ) _frameMinZ = cw;
          if (cw > _frameMaxZ) _frameMaxZ = cw;
        }
        if (collectInstanceIds) {
          _solidInstanceIds[gv] = instIdx;
        }

        if (vertColor != null) {
          // Rotate normal
          final lnx = nrm[v3] * invSx;
          final lny = nrm[v3 + 1] * invSy;
          final lnz = nrm[v3 + 2] * invSz;
          final nrx = qy * lnz - qz * lny + qw * lnx;
          final nry = qz * lnx - qx * lnz + qw * lny;
          final nrz = qx * lny - qy * lnx + qw * lnz;
          var wnx = lnx + 2.0 * (qy * nrz - qz * nry);
          var wny = lny + 2.0 * (qz * nrx - qx * nrz);
          var wnz = lnz + 2.0 * (qx * nry - qy * nrx);
          final nLen = math.sqrt(wnx * wnx + wny * wny + wnz * wnz);
          if (nLen > 1e-6) {
            final invN = 1.0 / nLen;
            wnx *= invN;
            wny *= invN;
            wnz *= invN;
          }

          final hex = vertColor[v];
          final cr = _srgbToLinearLut[(hex >> 16) & 0xFF];
          final cg = _srgbToLinearLut[(hex >> 8) & 0xFF];
          final cb = _srgbToLinearLut[hex & 0xFF];

          _solidColors[gv] = _shadeVertex(
            wx,
            wy,
            wz,
            wnx,
            wny,
            wnz,
            eyeX,
            eyeY,
            eyeZ,
            cr,
            cg,
            cb,
            rimR,
            rimG,
            rimB,
          );
        }
      }

      final tc = mesh.triangleCount;
      for (var t = 0; t < tc; t++) {
        final dst = (triBase + t) * 3;
        final src = t * 3;
        _solidAllIdx[dst] = vertBase + idx[src];
        _solidAllIdx[dst + 1] = vertBase + idx[src + 1];
        _solidAllIdx[dst + 2] = vertBase + idx[src + 2];
      }

      vertBase += vc;
      triBase += tc;
    }

    _solidVertCount = vertBase;
    return triBase;
  }

  void _sortSolidTriangles(int triBase, double minZ, double invZRange) {
    _solidBucketCounts.fillRange(0, _depthBuckets, 0);
    for (var t = 0; t < triBase; t++) {
      final t3 = t * 3;
      final i0 = _solidAllIdx[t3];
      final i1 = _solidAllIdx[t3 + 1];
      final i2 = _solidAllIdx[t3 + 2];

      final x0 = _solidXY[i0 * 2];
      final y0 = _solidXY[i0 * 2 + 1];
      final x1 = _solidXY[i1 * 2];
      final y1 = _solidXY[i1 * 2 + 1];
      final x2 = _solidXY[i2 * 2];
      final y2 = _solidXY[i2 * 2 + 1];

      if (!((x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0) < 0)) {
        _solidTriBuckets[t] = 0xFFFF;
        continue;
      }

      final avgZ =
          (_solidDepth[i0] + _solidDepth[i1] + _solidDepth[i2]) * (1.0 / 3.0);
      final bucket = _depthToBucket(avgZ, minZ, invZRange);
      if (bucket < 0) {
        _solidTriBuckets[t] = 0xFFFF;
        continue;
      }
      _solidTriBuckets[t] = bucket;
      _solidBucketCounts[bucket]++;
    }

    var acc = 0;
    for (var b = _depthBuckets - 1; b >= 0; b--) {
      _solidBucketOffsets[b] = acc;
      acc += _solidBucketCounts[b];
    }

    _solidCursor.setRange(0, _depthBuckets, _solidBucketOffsets);
    for (var t = 0; t < triBase; t++) {
      final bucket = _solidTriBuckets[t];
      if (bucket == 0xFFFF) continue;
      final dst = _solidCursor[bucket]++ * 3;
      final t3 = t * 3;
      _solidSortedIdx[dst] = _solidAllIdx[t3];
      _solidSortedIdx[dst + 1] = _solidAllIdx[t3 + 1];
      _solidSortedIdx[dst + 2] = _solidAllIdx[t3 + 2];
    }
  }

  Paint _buildSkinPaint(ui.Image? image) {
    if (image == null) {
      _cachedShader?.dispose();
      _cachedShader = null;
      _cachedShaderImage = null;
      return Paint();
    }
    if (!identical(_cachedShaderImage, image)) {
      _cachedShader?.dispose();
      _cachedShaderImage = image;
      _cachedShader = ui.ImageShader(
        image,
        TileMode.clamp,
        TileMode.clamp,
        Matrix4.identity().storage,
        filterQuality: FilterQuality.medium,
      );
    }
    return Paint()..shader = _cachedShader;
  }

  static Offset? _project(
    double x,
    double y,
    double z,
    Float64List m,
    double halfW,
    double halfH,
  ) {
    final cw = m[3] * x + m[7] * y + m[11] * z + m[15];
    if (cw <= 1e-4) return null;
    final invW = 1.0 / cw;
    final cx = (m[0] * x + m[4] * y + m[8] * z + m[12]) * invW;
    final cy = (m[1] * x + m[5] * y + m[9] * z + m[13]) * invW;
    return Offset(
      (cx * 0.5 + 0.5) * halfW * 2.0,
      (0.5 - cy * 0.5) * halfH * 2.0,
    );
  }

  /// Fast linear 3-lamp + hemisphere lighting matching reference `Shaders.kt`.
  static int _shadeVertex(
    double px,
    double py,
    double pz,
    double nx,
    double ny,
    double nz,
    double eyeX,
    double eyeY,
    double eyeZ,
    double cr,
    double cg,
    double cb,
    double rimR,
    double rimG,
    double rimB,
  ) {
    // Hemisphere sky ambient
    final hemi = 0.5 * ny + 0.5;
    final skyR = (0.485 + (1.0 - 0.485) * hemi) * (1.5 / math.pi);
    final skyG = (0.546 + (1.0 - 0.546) * hemi) * (1.5 / math.pi);
    final skyB = (0.624 + (1.0 - 0.624) * hemi) * (1.5 / math.pi);

    var r = cr * skyR;
    var g = cg * skyG;
    var b = cb * skyB;

    // View direction for subtle Blinn-Phong specular highlight
    var vx = eyeX - px;
    var vy = eyeY - py;
    var vz = eyeZ - pz;
    final vLen = math.sqrt(vx * vx + vy * vy + vz * vz);
    if (vLen > 1e-6) {
      final invV = 1.0 / vLen;
      vx *= invV;
      vy *= invV;
      vz *= invV;
    }

    // Key lamp (intensity 2.0)
    final nlKey = nx * _lKey.x + ny * _lKey.y + nz * _lKey.z;
    if (nlKey > 0) {
      final diff = nlKey * (2.0 / math.pi);
      final hx = _lKey.x + vx;
      final hy = _lKey.y + vy;
      final hz = _lKey.z + vz;
      final hLen = math.sqrt(hx * hx + hy * hy + hz * hz);
      var spec = 0.0;
      if (hLen > 1e-6) {
        final nh = math.max(0, (nx * hx + ny * hy + nz * hz) / hLen);
        final nh2 = nh * nh;
        final nh4 = nh2 * nh2;
        spec = nh4 * nh4 * 0.14 * nlKey;
      }
      r += cr * diff + spec;
      g += cg * diff + spec;
      b += cb * diff + spec;
    }

    // Rim lamp
    final nlRim = nx * _lRim.x + ny * _lRim.y + nz * _lRim.z;
    if (nlRim > 0) {
      final f = nlRim * (1.0 / math.pi);
      r += cr * f * rimR;
      g += cg * f * rimG;
      b += cb * f * rimB;
    }

    // Fill lamp (intensity 0.45)
    final nlFill = nx * _lFill.x + ny * _lFill.y + nz * _lFill.z;
    if (nlFill > 0) {
      final f = nlFill * (0.45 / math.pi);
      r += cr * f;
      g += cg * f;
      b += cb * f;
    }

    final ir = linearToSrgbByte(r);
    final ig = linearToSrgbByte(g);
    final ib = linearToSrgbByte(b);
    return 0xFF000000 | (ir << 16) | (ig << 8) | ib;
  }

  static Float64List _buildSrgbToLinearLut() {
    final lut = Float64List(256);
    for (var i = 0; i < 256; i++) {
      final c = i / 255.0;
      lut[i] = c <= 0.04045
          ? c / 12.92
          : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    }
    return lut;
  }

  static Uint8List _buildLinearToSrgbLut() {
    final lut = Uint8List(4096);
    for (var i = 0; i < 4096; i++) {
      final c = i / 4095.0;
      final srgb = c <= 0.0031308
          ? c * 12.92
          : 1.055 * math.pow(c, 1.0 / 2.4).toDouble() - 0.055;
      lut[i] = (srgb * 255.0).round().clamp(0, 255);
    }
    return lut;
  }
}
