import 'dart:typed_data';

import 'package:exercise_player_3d/src/models/exercise.dart';
import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:exercise_player_3d/src/models/exercise_equipment.dart';
import 'package:exercise_player_3d/src/models/exercise_rig.dart';

/// Exception thrown when an exercise asset cannot be located or fetched.
class ExerciseDataException implements Exception {
  /// Creates an [ExerciseDataException] with [message] and optional [cause].
  const ExerciseDataException(this.message, {this.cause});

  /// Human-readable error message.
  final String message;

  /// Optional underlying exception.
  final Object? cause;

  @override
  String toString() => cause == null
      ? 'ExerciseDataException: $message'
      : 'ExerciseDataException: $message ($cause)';
}

/// Complete set of parsed assets required to simulate and render one exercise clip.
class ExerciseSceneAssets {
  /// Creates an [ExerciseSceneAssets] bundle.
  const ExerciseSceneAssets({
    required this.clip,
    required this.rig,
    required this.equipment,
    required this.skinBytes,
  });

  /// Parsed `TTF1` exercise clip.
  final ExerciseClip clip;

  /// Verified shared body rig referenced by [clip].
  final ExerciseRig rig;

  /// Shared equipment meshes referenced by [clip], keyed by asset name.
  final Map<String, ExerciseEquipment> equipment;

  /// Raw encoded image bytes (JPEG/PNG) for the grayscale skin texture.
  final Uint8List skinBytes;
}

/// Pluggable data source for `TTF1` exercise catalogs, clips, rigs, equipment, and skins.
abstract class ExerciseDataSource {
  /// Loads the exercise catalog (`catalog.json`).
  Future<List<Exercise>> loadCatalog();

  /// Loads and parses `clips/<exerciseId>-<sex>.bin`.
  Future<ExerciseClip> loadClip(String exerciseId, ExerciseSex sex);

  /// Loads and parses `rigs/<rigName>.{json,bin}`.
  ///
  /// When [expectedSha256] is provided, implementations should verify the `.bin`
  /// SHA-256 digest matches.
  Future<ExerciseRig> loadRig(String rigName, {String? expectedSha256});

  /// Loads and parses `equipment/<name>.{json,bin}`.
  Future<ExerciseEquipment> loadEquipment(String name);

  /// Loads raw image bytes for `skins/<sex>.jpg`.
  Future<Uint8List> loadSkin(ExerciseSex sex);

  /// Loads a clip first, inspects its `TTF1` header, and fetches only the rig,
  /// equipment meshes, and skin texture needed for that clip in parallel.
  Future<ExerciseSceneAssets> loadScene(
    String exerciseId,
    ExerciseSex sex,
  ) async {
    final clip = await loadClip(exerciseId, sex);
    final header = clip.header;
    final equipmentNames = header.requiredEquipmentNames.toList();

    final rigFuture = loadRig(header.rig, expectedSha256: header.rigHash);
    final skinFuture = loadSkin(sex);
    final equipmentFutures = <Future<MapEntry<String, ExerciseEquipment>>>[
      for (final name in equipmentNames)
        loadEquipment(name).then((eq) => MapEntry(name, eq)),
    ];

    final rig = await rigFuture;
    final skinBytes = await skinFuture;
    final equipmentEntries = await Future.wait(equipmentFutures);

    return ExerciseSceneAssets(
      clip: clip,
      rig: rig,
      equipment: Map<String, ExerciseEquipment>.unmodifiable(
        Map<String, ExerciseEquipment>.fromEntries(equipmentEntries),
      ),
      skinBytes: skinBytes,
    );
  }

  /// Releases any resources held by this data source (e.g. HTTP clients).
  void dispose() {}
}
