import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:exercise_player_3d/src/data/exercise_data_source.dart';
import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/models/exercise.dart';
import 'package:exercise_player_3d/src/rendering/canvas_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_renderer.dart';
import 'package:exercise_player_3d/src/rendering/exercise_theme.dart';
import 'package:exercise_player_3d/src/rendering/scene_assembler.dart';
import 'package:exercise_player_3d/src/rendering/scene_pose_helper.dart';
import 'package:exercise_player_3d/src/rendering/skin_image_cache.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Headless pure-Flutter renderer that rasterizes a single static pose frame of
/// a `TTF1` exercise clip into encoded PNG bytes without mounting widgets.
///
/// Shares decoded skin textures across instances and `ExercisePlayer3D` widgets
/// via [SkinImageCache.shared], deduplicates identical concurrent requests, and
/// bounds concurrent scene loads and rasterizations to [maxConcurrent] in FIFO
/// order.
class ExerciseThumbnailRenderer {
  /// Creates an [ExerciseThumbnailRenderer] backed by [dataSource].
  ///
  /// Throws an [ArgumentError] if [maxConcurrent] is less than or equal to `0`.
  ExerciseThumbnailRenderer({
    required this.dataSource,
    this.maxConcurrent = 2,
  }) {
    if (maxConcurrent <= 0) {
      throw ArgumentError.value(
        maxConcurrent,
        'maxConcurrent',
        'Must be greater than 0',
      );
    }
  }

  /// Data source used to load clips, rigs, equipment, and skin textures.
  final ExerciseDataSource dataSource;

  /// Maximum number of concurrent load, rasterization, and PNG encode tasks.
  final int maxConcurrent;

  final CanvasExerciseRenderer _renderer = CanvasExerciseRenderer();
  final Map<String, ui.Image> _skinClones = <String, ui.Image>{};
  final Map<_ThumbnailKey, Completer<Uint8List>> _inFlight =
      <_ThumbnailKey, Completer<Uint8List>>{};
  final Queue<Completer<void>> _waitQueue = Queue<Completer<void>>();

  int _activeCount = 0;
  bool _disposed = false;

  /// Renders a static pose thumbnail of an exercise as PNG-encoded bytes.
  ///
  /// Either [exerciseId] or [exercise] with a non-empty [Exercise.id] must be
  /// provided. [size] dimensions must be finite and greater than `0`; logical
  /// dimensions are rounded to integer pixels clamped to at least `1`.
  ///
  /// Out-of-range [frame] values are clamped to `0 .. frameCount - 1`. Throws
  /// [ExerciseDataException] if the loaded clip has `0` frames, [ArgumentError]
  /// on invalid parameters, or [StateError] if this renderer has been disposed.
  Future<Uint8List> renderThumbnail({
    String? exerciseId,
    Exercise? exercise,
    ExerciseSex sex = ExerciseSex.male,
    Size size = const Size.square(168),
    int frame = 0,
    int muscle = 0,
    ExerciseTheme theme = ExerciseTheme.softBlue,
    Color accent = const Color(0xFFFF5A4E),
  }) {
    if (_disposed) {
      return Future<Uint8List>.error(
        StateError('ExerciseThumbnailRenderer has been disposed'),
      );
    }

    final effectiveId = exerciseId ?? exercise?.id;
    if (effectiveId == null || effectiveId.isEmpty) {
      return Future<Uint8List>.error(
        ArgumentError(
          'Either exerciseId or exercise with a non-empty id must be provided.',
        ),
      );
    }

    if (!size.width.isFinite ||
        !size.height.isFinite ||
        size.width <= 0 ||
        size.height <= 0) {
      return Future<Uint8List>.error(
        ArgumentError.value(
          size,
          'size',
          'Width and height must be finite and greater than 0',
        ),
      );
    }

    final pixelWidth = math.max(1, size.width.round());
    final pixelHeight = math.max(1, size.height.round());

    final key = _ThumbnailKey(
      exerciseId: effectiveId,
      sex: sex,
      pixelWidth: pixelWidth,
      pixelHeight: pixelHeight,
      frame: frame,
      muscle: muscle,
      theme: theme,
      accent: accent,
      muscleShares: exercise == null
          ? const <ExerciseMuscle>[]
          : List<ExerciseMuscle>.unmodifiable(exercise.muscles),
    );

    final existing = _inFlight[key];
    if (existing != null) {
      return existing.future;
    }

    final completer = Completer<Uint8List>();
    _inFlight[key] = completer;

    unawaited(
      _runRender(
        key: key,
        completer: completer,
        exercise: exercise,
      ),
    );
    return completer.future;
  }

  /// Releases the underlying renderer, retained skin texture clones, and fails
  /// any queued or in-flight requests immediately with a [StateError].
  ///
  /// Safe to call multiple times.
  void dispose() {
    if (_disposed) return;
    _disposed = true;

    while (_waitQueue.isNotEmpty) {
      final waiter = _waitQueue.removeFirst();
      if (!waiter.isCompleted) {
        waiter.completeError(
          StateError('ExerciseThumbnailRenderer has been disposed'),
        );
      }
    }

    for (final entry in _inFlight.values) {
      if (!entry.isCompleted) {
        entry.completeError(
          StateError('ExerciseThumbnailRenderer has been disposed'),
        );
      }
    }
    _inFlight.clear();

    // Dispose the renderer (and its cached ImageShader) before the underlying
    // cloned skin ui.Image handles.
    _renderer.dispose();
    for (final image in _skinClones.values) {
      image.dispose();
    }
    _skinClones.clear();
  }

  Future<void> _acquireSlot() async {
    if (_disposed) {
      throw StateError('ExerciseThumbnailRenderer has been disposed');
    }
    if (_activeCount < maxConcurrent) {
      _activeCount++;
      return;
    }
    final waiter = Completer<void>();
    _waitQueue.addLast(waiter);
    await waiter.future;
  }

  void _releaseSlot() {
    if (!_disposed && _waitQueue.isNotEmpty) {
      _waitQueue.removeFirst().complete();
      return;
    }
    _activeCount--;
  }

  Future<void> _runRender({
    required _ThumbnailKey key,
    required Completer<Uint8List> completer,
    required Exercise? exercise,
  }) async {
    try {
      await _acquireSlot();
      try {
        if (_disposed) {
          throw StateError('ExerciseThumbnailRenderer has been disposed');
        }

        final assets = await dataSource.loadScene(key.exerciseId, key.sex);
        if (_disposed) {
          throw StateError('ExerciseThumbnailRenderer has been disposed');
        }

        final skin = SkinningEngine(clip: assets.clip, rig: assets.rig);
        if (skin.frames <= 0) {
          throw ExerciseDataException(
            'Clip "${key.exerciseId}" (${key.sex.key}) has 0 frames',
          );
        }

        final skinImage = await _acquireSkinImage(assets.skinBytes);
        if (_disposed) {
          throw StateError('ExerciseThumbnailRenderer has been disposed');
        }

        final clampedFrame = key.frame.clamp(0, skin.frames - 1);
        final camera = OrbitCamera();
        ScenePoseHelper.applyClipFraming(camera, assets.clip);
        final assembler = SceneAssembler(assets: assets, skin: skin);
        final paintWeights = ScenePoseHelper.computeMusclePaintWeights(
          skin,
          exercise: exercise,
          selectedMuscle: key.muscle,
        );

        skin.pose(clampedFrame);
        assembler.updateTransforms(skin);

        final recorder = ui.PictureRecorder();
        var recorded = false;
        final ui.Picture picture;
        try {
          final size = Size(
            key.pixelWidth.toDouble(),
            key.pixelHeight.toDouble(),
          );
          final canvas = Canvas(
            recorder,
            Rect.fromLTWH(0, 0, size.width, size.height),
          );
          _renderer.render(
            canvas,
            size,
            RenderSceneData(
              skin: skin,
              camera: camera,
              equipment: assembler.instances,
              paintWeights: paintWeights,
              theme: key.theme,
              accent: key.accent,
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
          rasterized = await picture.toImage(key.pixelWidth, key.pixelHeight);
        } finally {
          picture.dispose();
        }

        final Uint8List pngBytes;
        try {
          if (_disposed) {
            throw StateError('ExerciseThumbnailRenderer has been disposed');
          }
          final byteData = await rasterized.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (_disposed) {
            throw StateError('ExerciseThumbnailRenderer has been disposed');
          }
          if (byteData == null) {
            throw StateError(
              'Failed to encode PNG thumbnail for "${key.exerciseId}" (${key.sex.key})',
            );
          }
          pngBytes = byteData.buffer.asUint8List(
            byteData.offsetInBytes,
            byteData.lengthInBytes,
          );
        } finally {
          rasterized.dispose();
        }

        if (!completer.isCompleted) {
          completer.complete(pngBytes);
        }
      } finally {
        _releaseSlot();
      }
    } on Object catch (error, stackTrace) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    } finally {
      if (identical(_inFlight[key], completer)) {
        _inFlight.remove(key);
      }
    }
  }

  Future<ui.Image?> _acquireSkinImage(Uint8List skinBytes) async {
    if (skinBytes.isEmpty) return null;
    final fingerprint = SkinImageCache.fingerprint(skinBytes);
    final cached = _skinClones.remove(fingerprint);
    if (cached != null) {
      _skinClones[fingerprint] = cached;
      return cached;
    }

    final acquired = await SkinImageCache.shared.acquire(
      skinBytes,
      key: fingerprint,
    );
    if (_disposed) {
      acquired?.dispose();
      throw StateError('ExerciseThumbnailRenderer has been disposed');
    }
    if (acquired == null) return null;

    final existing = _skinClones.remove(fingerprint);
    if (existing != null) {
      _skinClones[fingerprint] = existing;
      acquired.dispose();
      return existing;
    }
    while (_skinClones.length >= SkinImageCache.defaultCapacity) {
      final oldestKey = _skinClones.keys.first;
      final oldest = _skinClones.remove(oldestKey);
      if (oldest != null) {
        // Release the cached ImageShader before disposing the evicted image.
        _renderer.dispose();
        oldest.dispose();
      }
    }
    _skinClones[fingerprint] = acquired;
    return acquired;
  }
}

@immutable
class _ThumbnailKey {
  const _ThumbnailKey({
    required this.exerciseId,
    required this.sex,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.frame,
    required this.muscle,
    required this.theme,
    required this.accent,
    required this.muscleShares,
  });

  final String exerciseId;
  final ExerciseSex sex;
  final int pixelWidth;
  final int pixelHeight;
  final int frame;
  final int muscle;
  final ExerciseTheme theme;
  final Color accent;
  final List<ExerciseMuscle> muscleShares;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ThumbnailKey &&
          other.exerciseId == exerciseId &&
          other.sex == sex &&
          other.pixelWidth == pixelWidth &&
          other.pixelHeight == pixelHeight &&
          other.frame == frame &&
          other.muscle == muscle &&
          other.theme == theme &&
          other.accent == accent &&
          listEquals(other.muscleShares, muscleShares);

  @override
  int get hashCode => Object.hash(
        exerciseId,
        sex,
        pixelWidth,
        pixelHeight,
        frame,
        muscle,
        theme,
        accent,
        Object.hashAll(muscleShares),
      );
}
