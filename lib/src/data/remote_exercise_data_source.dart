import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:exercise_player_3d/src/data/exercise_data_source.dart';
import 'package:exercise_player_3d/src/format/anatomy_parser.dart';
import 'package:exercise_player_3d/src/format/catalog_parser.dart';
import 'package:exercise_player_3d/src/format/equipment_parser.dart';
import 'package:exercise_player_3d/src/format/rig_parser.dart';
import 'package:exercise_player_3d/src/format/ttf1_parser.dart';
import 'package:exercise_player_3d/src/models/body_anatomy.dart';
import 'package:exercise_player_3d/src/models/exercise.dart';
import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:exercise_player_3d/src/models/exercise_equipment.dart';
import 'package:exercise_player_3d/src/models/exercise_rig.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// Resolves a relative exercise asset path (such as `clips/barbell-bench-press-male.bin`,
/// `rigs/body-grip-male.bin`, or `skins/male.jpg`) into a downloadable [Uri].
///
/// Supports asynchronous resolution so apps can generate signed URLs for
/// Firebase Storage, Amazon S3, CloudFront, or custom CDNs.
typedef ExerciseUrlResolver = FutureOr<Uri> Function(String relativePath);

/// Lazy HTTP/CDN [ExerciseDataSource] with optional atomic local disk caching.
///
/// When [loadScene] is called:
/// 1. Fetches `clips/<id>-<sex>.bin` first (from disk cache or network).
/// 2. Parses its `TTF1` JSON header to discover the exact `rig`, `rigHash`, and
///    required `equipment` names.
/// 3. Downloads only missing shared `rigs/`, `equipment/`, and `skins/` files,
///    persisting each file atomically via a temporary file + rename.
class RemoteExerciseDataSource extends ExerciseDataSource {
  /// Creates a [RemoteExerciseDataSource] using a custom [urlResolver].
  RemoteExerciseDataSource({
    required this.urlResolver,
    this.cacheDir,
    http.Client? client,
    this.headers = const {},
    this.verifyRigHash = true,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  /// Creates a [RemoteExerciseDataSource] rooted at a static [baseUri]
  /// (e.g. a CDN or GitHub raw data folder).
  factory RemoteExerciseDataSource.baseUrl(
    Uri baseUri, {
    Directory? cacheDir,
    http.Client? client,
    Map<String, String> headers = const {},
    bool verifyRigHash = true,
  }) {
    final normalized = baseUri.path.endsWith('/')
        ? baseUri
        : baseUri.replace(path: '${baseUri.path}/');
    return RemoteExerciseDataSource(
      urlResolver: normalized.resolve,
      cacheDir: cacheDir,
      client: client,
      headers: headers,
      verifyRigHash: verifyRigHash,
    );
  }

  /// Resolves relative asset paths to remote [Uri]s.
  final ExerciseUrlResolver urlResolver;

  /// Optional local directory for atomic disk caching. When `null` (e.g. on Web),
  /// shared assets are still cached in memory for the lifetime of this instance.
  final Directory? cacheDir;

  /// Optional HTTP headers added to every request.
  final Map<String, String> headers;

  /// Whether to verify `rigs/<rig>.bin` against `ClipHeader.rigHash`.
  final bool verifyRigHash;

  final http.Client _client;
  final bool _ownsClient;

  final Map<String, Future<Uint8List>> _inFlight = {};
  final Map<String, ExerciseRig> _rigCache = {};
  final Map<String, ExerciseEquipment> _equipmentCache = {};
  final Map<ExerciseSex, Uint8List> _skinCache = {};
  final Map<ExerciseSex, BodyAnatomy> _anatomyCache = {};
  int _tempCounter = 0;

  @override
  Future<List<Exercise>> loadCatalog() async {
    final bytes = await _fetchOrRead('catalog.json');
    return CatalogParser.parseBytes(bytes);
  }

  @override
  Future<ExerciseClip> loadClip(String exerciseId, ExerciseSex sex) async {
    final bytes = await _fetchOrRead('clips/$exerciseId-${sex.key}.bin');
    return Ttf1Parser.parseClip(bytes);
  }

  @override
  Future<ExerciseRig> loadRig(String rigName, {String? expectedSha256}) async {
    final cached = _rigCache[rigName];
    if (cached != null) {
      if (!verifyRigHash ||
          expectedSha256 == null ||
          cached.sha256Hash == null ||
          cached.sha256Hash!.toLowerCase() == expectedSha256.toLowerCase()) {
        return cached;
      }
      _rigCache.remove(rigName);
    }

    final jsonPath = 'rigs/$rigName.json';
    final binPath = 'rigs/$rigName.bin';
    final results = await Future.wait([
      _fetchOrRead(jsonPath),
      _fetchOrRead(binPath),
    ]);

    try {
      final rig = RigParser.parse(
        headerJson: utf8.decode(results[0]),
        binary: results[1],
        expectedSha256: verifyRigHash ? expectedSha256 : null,
      );
      _rigCache[rigName] = rig;
      return rig;
    } on RigHashMismatchException {
      // If a stale/corrupt cached rig existed on disk, evict and re-fetch once.
      if (cacheDir != null) {
        final refreshed = await Future.wait([
          _fetchOrRead(jsonPath, forceRefresh: true),
          _fetchOrRead(binPath, forceRefresh: true),
        ]);
        final rig = RigParser.parse(
          headerJson: utf8.decode(refreshed[0]),
          binary: refreshed[1],
          expectedSha256: verifyRigHash ? expectedSha256 : null,
        );
        _rigCache[rigName] = rig;
        return rig;
      }
      rethrow;
    }
  }

  @override
  Future<ExerciseEquipment> loadEquipment(String name) async {
    final cached = _equipmentCache[name];
    if (cached != null) return cached;

    final results = await Future.wait([
      _fetchOrRead('equipment/$name.json'),
      _fetchOrRead('equipment/$name.bin'),
    ]);
    final eq = EquipmentParser.parse(
      headerJson: utf8.decode(results[0]),
      binary: results[1],
    );
    _equipmentCache[name] = eq;
    return eq;
  }

  @override
  Future<Uint8List> loadSkin(ExerciseSex sex) async {
    final cached = _skinCache[sex];
    if (cached != null) return cached;

    final bytes = await _fetchOrRead('skins/${sex.key}.jpg');
    _skinCache[sex] = bytes;
    return bytes;
  }

  @override
  Future<BodyAnatomy> loadAnatomy(ExerciseSex sex) async {
    final cached = _anatomyCache[sex];
    if (cached != null) return cached;

    final List<Uint8List> results;
    try {
      results = await Future.wait([
        _fetchOrRead('anatomy/${sex.key}.json'),
        _fetchOrRead('anatomy/${sex.key}.bin'),
      ]);
    } on ExerciseDataException {
      final fallback = await super.loadAnatomy(sex);
      _anatomyCache[sex] = fallback;
      return fallback;
    }

    final anatomy = AnatomyParser.parse(
      headerJson: utf8.decode(results[0]),
      binary: results[1],
    );
    _anatomyCache[sex] = anatomy;
    return anatomy;
  }

  Future<Uint8List> _fetchOrRead(
    String relativePath, {
    bool forceRefresh = false,
  }) async {
    final diskFile = _cacheFile(relativePath);
    if (!forceRefresh && diskFile != null && diskFile.existsSync()) {
      return diskFile.readAsBytes();
    }

    if (!forceRefresh) {
      final existing = _inFlight[relativePath];
      if (existing != null) return existing;
    }

    final future = _downloadAndPersist(relativePath, diskFile);
    _inFlight[relativePath] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[relativePath], future)) {
        unawaited(_inFlight.remove(relativePath));
      }
    }
  }

  Future<Uint8List> _downloadAndPersist(
    String relativePath,
    File? diskFile,
  ) async {
    final uri = await urlResolver(relativePath);
    final http.Response response;
    try {
      response = await _client.get(uri, headers: headers);
    } on Object catch (e) {
      throw ExerciseDataException('Network error fetching $uri', cause: e);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ExerciseDataException(
        'HTTP ${response.statusCode} fetching $uri',
      );
    }
    final bytes = response.bodyBytes;
    if (diskFile != null) {
      await _writeAtomically(diskFile, bytes);
    }
    return bytes;
  }

  File? _cacheFile(String relativePath) {
    final dir = cacheDir;
    if (dir == null) return null;
    if (relativePath.contains(r'\')) {
      throw ExerciseDataException(
        'Refusing to resolve cache path outside cache directory: "$relativePath"',
      );
    }
    final segments = relativePath.split('/');
    for (final segment in segments) {
      if (segment.isEmpty || segment == '.' || segment == '..') {
        throw ExerciseDataException(
          'Refusing to resolve cache path outside cache directory: "$relativePath"',
        );
      }
    }
    final joined = p.joinAll([dir.path, ...segments]);
    final rootAbs = p.normalize(p.absolute(dir.path));
    final targetAbs = p.normalize(p.absolute(joined));
    if (!p.isWithin(rootAbs, targetAbs)) {
      throw ExerciseDataException(
        'Refusing to resolve cache path outside cache directory: "$relativePath"',
      );
    }
    return File(targetAbs);
  }

  Future<void> _writeAtomically(File target, Uint8List bytes) async {
    final parent = target.parent;
    if (!parent.existsSync()) {
      await parent.create(recursive: true);
    }
    final tmp = File(
      '${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}.${_tempCounter++}',
    );
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
    } on Object {
      if (tmp.existsSync()) {
        await tmp.delete();
      }
      rethrow;
    }
  }

  @override
  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }
}
