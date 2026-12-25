import 'dart:async';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

class _InFlightDecode {
  final List<Completer<ui.Image?>> waiters = <Completer<ui.Image?>>[];
}

/// Internal bounded LRU cache of decoded skin textures keyed by byte content
/// fingerprint (`length` + SHA-256).
///
/// Concurrent requests for identical bytes share a single
/// `ui.instantiateImageCodec` decode, and every caller receives an independent
/// [ui.Image.clone] handle safe to dispose locally without affecting siblings
/// or evicted cache entries.
@internal
class SkinImageCache {
  /// Creates a [SkinImageCache] retaining up to [capacity] decoded master
  /// images.
  ///
  /// Throws an [ArgumentError] if [capacity] is less than or equal to `0`.
  SkinImageCache({this.capacity = defaultCapacity}) {
    if (capacity <= 0) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
  }

  /// Default LRU capacity (`4`: covers `male`, `female`, and up to 2 custom skins).
  static const int defaultCapacity = 4;

  /// Shared process-wide cache used by players and headless renderers.
  static final SkinImageCache shared = SkinImageCache();

  /// Returns the content fingerprint (`length` + SHA-256) used to key cache
  /// entries for [skinBytes].
  static String fingerprint(Uint8List skinBytes) =>
      '${skinBytes.length}:${sha256.convert(skinBytes)}';

  /// Maximum number of decoded master images retained before LRU eviction.
  final int capacity;

  final Map<String, ui.Image> _entries = <String, ui.Image>{};
  final Map<String, _InFlightDecode> _inFlight = <String, _InFlightDecode>{};

  int _decodeCount = 0;
  int _generation = 0;

  /// Number of `ui.instantiateImageCodec` attempts performed since creation or
  /// last [clear].
  @visibleForTesting
  int get debugDecodeCount => _decodeCount;

  /// Number of master [ui.Image] entries currently retained in the LRU cache.
  @visibleForTesting
  int get debugCacheLength => _entries.length;

  /// Acquires an independent [ui.Image] handle for [skinBytes].
  ///
  /// Callers that already computed [fingerprint] for [skinBytes] may pass it as
  /// [key] to avoid hashing twice. Returns `null` immediately for empty bytes
  /// or if decoding fails. Callers own the returned handle and must call
  /// `dispose()` on it when done.
  Future<ui.Image?> acquire(Uint8List skinBytes, {String? key}) {
    if (skinBytes.isEmpty) {
      return Future<ui.Image?>.value();
    }

    final cacheKey = key ?? fingerprint(skinBytes);
    final cached = _entries.remove(cacheKey);
    if (cached != null) {
      _entries[cacheKey] = cached;
      return Future<ui.Image?>.value(cached.clone());
    }

    final existing = _inFlight[cacheKey];
    if (existing != null) {
      final completer = Completer<ui.Image?>();
      existing.waiters.add(completer);
      return completer.future;
    }

    final inFlight = _InFlightDecode();
    final completer = Completer<ui.Image?>();
    inFlight.waiters.add(completer);
    _inFlight[cacheKey] = inFlight;

    unawaited(_decode(cacheKey, skinBytes, inFlight, _generation));
    return completer.future;
  }

  /// Disposes all cached master images, clears entries and in-flight tracking,
  /// and resets [debugDecodeCount] to `0`.
  @visibleForTesting
  void clear() {
    _generation++;
    for (final image in _entries.values) {
      image.dispose();
    }
    _entries.clear();
    _inFlight.clear();
    _decodeCount = 0;
  }

  Future<void> _decode(
    String key,
    Uint8List skinBytes,
    _InFlightDecode inFlight,
    int generation,
  ) async {
    ui.Image? master;
    ui.Codec? codec;
    try {
      _decodeCount++;
      codec = await ui.instantiateImageCodec(skinBytes);
      final frameInfo = await codec.getNextFrame();
      master = frameInfo.image;
    } on Object {
      // Allow rendering without skin texture if bytes are synthetic/unrecognized.
      master = null;
    } finally {
      codec?.dispose();
    }

    if (identical(_inFlight[key], inFlight)) {
      _inFlight.remove(key);
    }

    if (master == null) {
      for (final waiter in inFlight.waiters) {
        if (!waiter.isCompleted) {
          waiter.complete(null);
        }
      }
      return;
    }

    // Clone for every waiter before inserting/evicting or discarding master so
    // no waiter can observe a disposed master handle.
    final clones = <ui.Image>[];
    var masterOwnedByCache = false;
    var completedCount = 0;
    try {
      for (var i = 0; i < inFlight.waiters.length; i++) {
        clones.add(master.clone());
      }

      if (generation != _generation) {
        final stale = master;
        master = null;
        stale.dispose();
      } else {
        _entries.remove(key)?.dispose();
        while (_entries.length >= capacity) {
          final oldestKey = _entries.keys.first;
          _entries.remove(oldestKey)?.dispose();
        }
        _entries[key] = master;
        masterOwnedByCache = true;
      }

      for (; completedCount < inFlight.waiters.length; completedCount++) {
        final waiter = inFlight.waiters[completedCount];
        if (!waiter.isCompleted) {
          waiter.complete(clones[completedCount]);
        } else {
          clones[completedCount].dispose();
        }
      }
    } on Object catch (error, stackTrace) {
      if (!masterOwnedByCache) {
        master?.dispose();
      }
      for (var i = completedCount; i < clones.length; i++) {
        clones[i].dispose();
      }
      for (var i = completedCount; i < inFlight.waiters.length; i++) {
        final waiter = inFlight.waiters[i];
        if (!waiter.isCompleted) {
          waiter.completeError(error, stackTrace);
        }
      }
    }
  }
}
