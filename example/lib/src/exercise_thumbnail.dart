import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:exercise_player_3d/exercise_player_3d.dart';
// Keep example compatible with both Flutter 3.27+ and 3.50+.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Bounded in-memory LRU cache of PNG-encoded 3D exercise thumbnails backed by
/// a single [ExerciseThumbnailRenderer].
class ExerciseThumbnailCache {
  /// Creates a thumbnail cache wrapping an [ExerciseThumbnailRenderer] for
  /// [dataSource].
  ///
  /// Throws an [ArgumentError] if [capacity] is less than or equal to `0`.
  ExerciseThumbnailCache({
    required ExerciseDataSource dataSource,
    int capacity = defaultCapacity,
    int maxConcurrent = 2,
  })  : capacity = _validateCapacity(capacity),
        _renderer = ExerciseThumbnailRenderer(
          dataSource: dataSource,
          maxConcurrent: maxConcurrent,
        );

  static int _validateCapacity(int capacity) {
    if (capacity <= 0) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be greater than 0');
    }
    return capacity;
  }

  /// Default maximum number of cached PNG thumbnails retained in memory.
  static const int defaultCapacity = 96;

  /// Maximum number of PNG thumbnails retained in the LRU cache.
  final int capacity;

  final ExerciseThumbnailRenderer _renderer;
  final LinkedHashMap<_ThumbnailCacheKey, Uint8List> _entries =
      LinkedHashMap<_ThumbnailCacheKey, Uint8List>();
  final Map<_ThumbnailCacheKey, Future<Uint8List>> _inFlight =
      <_ThumbnailCacheKey, Future<Uint8List>>{};

  bool _disposed = false;

  /// Number of thumbnails currently stored in the cache.
  int get length => _entries.length;

  /// Whether [dispose] has been called.
  bool get isDisposed => _disposed;

  Uint8List? _lookup(_ThumbnailCacheKey key) {
    final hit = _entries.remove(key);
    if (hit != null) {
      _entries[key] = hit;
    }
    return hit;
  }

  /// Returns cached PNG bytes for the given key, promoting it to most-recently
  /// used, or `null` on a cache miss or after disposal.
  Uint8List? getCached({
    required String exerciseId,
    required ExerciseSex sex,
    required ExerciseTheme theme,
    required int pixelWidth,
    required int pixelHeight,
  }) {
    if (_disposed) return null;
    return _lookup(
      _ThumbnailCacheKey(
        exerciseId: exerciseId,
        sex: sex,
        theme: theme,
        pixelWidth: pixelWidth,
        pixelHeight: pixelHeight,
      ),
    );
  }

  /// Returns cached PNG bytes or renders and caches the thumbnail on a miss.
  ///
  /// Concurrent calls with identical parameters share one in-flight render.
  /// Throws [ArgumentError] if [pixelWidth] or [pixelHeight] is `<= 0`, or
  /// [StateError] if disposed before or during rendering.
  Future<Uint8List> load({
    required Exercise exercise,
    required ExerciseSex sex,
    required ExerciseTheme theme,
    required int pixelWidth,
    required int pixelHeight,
  }) {
    if (_disposed) {
      return Future<Uint8List>.error(
        StateError('ExerciseThumbnailCache has been disposed'),
      );
    }
    if (pixelWidth <= 0) {
      return Future<Uint8List>.error(
        ArgumentError.value(pixelWidth, 'pixelWidth', 'Must be greater than 0'),
      );
    }
    if (pixelHeight <= 0) {
      return Future<Uint8List>.error(
        ArgumentError.value(
          pixelHeight,
          'pixelHeight',
          'Must be greater than 0',
        ),
      );
    }

    final key = _ThumbnailCacheKey(
      exerciseId: exercise.id,
      sex: sex,
      theme: theme,
      pixelWidth: pixelWidth,
      pixelHeight: pixelHeight,
    );
    final cached = _lookup(key);
    if (cached != null) {
      return Future<Uint8List>.value(cached);
    }

    final existing = _inFlight[key];
    if (existing != null) {
      return existing;
    }

    late final Future<Uint8List> future;
    future = _renderAndStore(key, exercise).whenComplete(() {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    });
    _inFlight[key] = future;
    return future;
  }

  Future<Uint8List> _renderAndStore(
    _ThumbnailCacheKey key,
    Exercise exercise,
  ) async {
    final bytes = await _renderer.renderThumbnail(
      exercise: exercise,
      sex: key.sex,
      size: Size(key.pixelWidth.toDouble(), key.pixelHeight.toDouble()),
      theme: key.theme,
    );
    if (_disposed) {
      throw StateError('ExerciseThumbnailCache has been disposed');
    }
    _entries.remove(key);
    _entries[key] = bytes;
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
    return bytes;
  }

  /// Disposes the underlying [ExerciseThumbnailRenderer] and clears cached PNGs.
  ///
  /// Safe to call multiple times.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _inFlight.clear();
    _entries.clear();
    _renderer.dispose();
  }
}

/// Lazy 3D thumbnail preview widget backed by an [ExerciseThumbnailCache].
class ExerciseThumbnailPreview extends StatefulWidget {
  /// Creates a thumbnail preview for [exercise].
  const ExerciseThumbnailPreview({
    required this.cache,
    required this.exercise,
    required this.sex,
    required this.theme,
    this.size = 48,
    super.key,
  });

  /// Shared thumbnail cache and renderer.
  final ExerciseThumbnailCache cache;

  /// Exercise whose static pose thumbnail is displayed.
  final Exercise exercise;

  /// Body model sex used for the thumbnail pose.
  final ExerciseSex sex;

  /// Backdrop and lighting theme used for the thumbnail render.
  final ExerciseTheme theme;

  /// Logical square dimension in density-independent pixels.
  final double size;

  @override
  State<ExerciseThumbnailPreview> createState() =>
      _ExerciseThumbnailPreviewState();
}

class _ExerciseThumbnailPreviewState extends State<ExerciseThumbnailPreview> {
  Uint8List? _bytes;
  bool _hasError = false;
  int _pixelSize = 0;
  int _requestId = 0;

  int _computePixelSize(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    return (widget.size * dpr).round().clamp(32, 168);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextPixelSize = _computePixelSize(context);
    if (nextPixelSize != _pixelSize) {
      _pixelSize = nextPixelSize;
      _resolveThumbnail();
    }
  }

  @override
  void didUpdateWidget(covariant ExerciseThumbnailPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextPixelSize = _computePixelSize(context);
    final changed = widget.exercise.id != oldWidget.exercise.id ||
        widget.sex != oldWidget.sex ||
        widget.theme != oldWidget.theme ||
        !identical(widget.cache, oldWidget.cache) ||
        widget.size != oldWidget.size ||
        nextPixelSize != _pixelSize;
    if (changed) {
      _pixelSize = nextPixelSize;
      _resolveThumbnail();
    }
  }

  @override
  void dispose() {
    _requestId++;
    super.dispose();
  }

  void _resolveThumbnail() {
    final requestId = ++_requestId;
    final pixelSize = _pixelSize;
    final cached = widget.cache.getCached(
      exerciseId: widget.exercise.id,
      sex: widget.sex,
      theme: widget.theme,
      pixelWidth: pixelSize,
      pixelHeight: pixelSize,
    );
    if (cached != null) {
      _bytes = cached;
      _hasError = false;
      return;
    }

    _bytes = null;
    _hasError = false;
    unawaited(_loadThumbnail(requestId: requestId, pixelSize: pixelSize));
  }

  Future<void> _loadThumbnail({
    required int requestId,
    required int pixelSize,
  }) async {
    try {
      final bytes = await widget.cache.load(
        exercise: widget.exercise,
        sex: widget.sex,
        theme: widget.theme,
        pixelWidth: pixelSize,
        pixelHeight: pixelSize,
      );
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _bytes = bytes;
        _hasError = false;
      });
    } on Object {
      // Absorb ExerciseDataException, StateError (e.g. disposed cache), and
      // any decode/format error so a single failure falls back to an icon.
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _bytes = null;
        _hasError = true;
      });
    }
  }

  Widget _buildFallback(ColorScheme colorScheme) {
    return Center(
      child: Icon(
        Icons.fitness_center,
        size: widget.size * 0.5,
        color: colorScheme.onSurfaceVariant,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final radius = widget.size >= 40 ? 8.0 : 6.0;
    final bytes = _bytes;

    final Widget content;
    if (bytes != null) {
      content = Image.memory(
        bytes,
        width: widget.size,
        height: widget.size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) =>
            _buildFallback(colorScheme),
      );
    } else if (_hasError) {
      content = _buildFallback(colorScheme);
    } else {
      content = const SizedBox.expand();
    }

    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: widget.size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

@immutable
class _ThumbnailCacheKey {
  const _ThumbnailCacheKey({
    required this.exerciseId,
    required this.sex,
    required this.theme,
    required this.pixelWidth,
    required this.pixelHeight,
  });

  final String exerciseId;
  final ExerciseSex sex;
  final ExerciseTheme theme;
  final int pixelWidth;
  final int pixelHeight;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ThumbnailCacheKey &&
          other.exerciseId == exerciseId &&
          other.sex == sex &&
          other.theme == theme &&
          other.pixelWidth == pixelWidth &&
          other.pixelHeight == pixelHeight;

  @override
  int get hashCode => Object.hash(
        exerciseId,
        sex,
        theme,
        pixelWidth,
        pixelHeight,
      );
}
