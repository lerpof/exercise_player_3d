import 'dart:typed_data';

import 'package:exercise_player_3d/src/format/anatomy_parser.dart';
import 'package:exercise_player_3d/src/models/body_anatomy.dart';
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

/// Complete set of parsed assets required to render a standalone 3D muscle map.
class MuscleMapSceneAssets {
  /// Creates a [MuscleMapSceneAssets] bundle.
  const MuscleMapSceneAssets({
    required this.anatomy,
    required this.rig,
    required this.rigName,
    required this.skinBytes,
  });

  /// Full-body muscle-to-triangle mapping for the target sex.
  final BodyAnatomy anatomy;

  /// Standing skeletal body rig used for rest-pose rendering.
  final ExerciseRig rig;

  /// Resolved rig asset name (e.g. `body-palm-flat-male` or `body-grip-male`).
  final String rigName;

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

  /// Loads or derives the full-body [BodyAnatomy] muscle mapping for [sex].
  ///
  /// Built-in data sources check for `anatomy/<sex>.{json,bin}` first and fall
  /// back to this default implementation when those assets are absent. The
  /// fallback runs a greedy set-cover over [loadCatalog] to load only the
  /// minimal covering clips and merges their face groups via
  /// [AnatomyParser.deriveFromFaceGroups].
  Future<BodyAnatomy> loadAnatomy(ExerciseSex sex) async {
    final defaultRig = 'body-palm-flat-${sex.key}';
    final catalog = await loadCatalog();
    if (catalog.isEmpty) {
      return BodyAnatomy(
        rig: defaultRig,
        muscles: const [],
        counts: const [],
        faces: Uint16List(0),
      );
    }

    final exerciseMuscles = <Set<String>>[
      for (final exercise in catalog)
        {
          for (final muscle in exercise.muscles)
            if (muscle.name.trim().isNotEmpty) muscle.name,
        },
    ];
    final uncovered = <String>{
      for (final muscles in exerciseMuscles) ...muscles,
    };
    if (uncovered.isEmpty) {
      return BodyAnatomy(
        rig: defaultRig,
        muscles: const [],
        counts: const [],
        faces: Uint16List(0),
      );
    }

    final coveringExercises = <Exercise>[];
    final used = List<bool>.filled(catalog.length, false);
    while (uncovered.isNotEmpty) {
      var bestIndex = -1;
      var bestGain = 0;
      for (var i = 0; i < catalog.length; i++) {
        if (used[i]) continue;
        var gain = 0;
        for (final name in exerciseMuscles[i]) {
          if (uncovered.contains(name)) gain++;
        }
        if (gain > bestGain) {
          bestGain = gain;
          bestIndex = i;
        }
      }
      if (bestIndex < 0 || bestGain == 0) break;
      used[bestIndex] = true;
      coveringExercises.add(catalog[bestIndex]);
      uncovered.removeAll(exerciseMuscles[bestIndex]);
    }

    final clips = await Future.wait([
      for (final exercise in coveringExercises) loadClip(exercise.id, sex),
    ]);

    final faceGroups = <({
      List<String> muscleNames,
      List<int> counts,
      Uint16List faces,
    })>[];
    for (var i = 0; i < coveringExercises.length; i++) {
      final clip = clips[i];
      final faces = clip.faces;
      if (faces == null || faces.isEmpty || clip.header.counts.length <= 1) {
        continue;
      }
      faceGroups.add(
        (
          muscleNames: [for (final m in coveringExercises[i].muscles) m.name],
          counts: clip.header.counts,
          faces: faces,
        ),
      );
    }

    return AnatomyParser.deriveFromFaceGroups(
      rig: defaultRig,
      clips: faceGroups,
    );
  }

  /// Loads the [BodyAnatomy], standing [ExerciseRig], and skin texture needed
  /// to render a standalone 3D muscle map for [sex].
  ///
  /// When [rigName] is omitted, resolves `anatomy.rig` and falls back to
  /// `'body-grip-${sex.key}'` if `'body-palm-flat-${sex.key}'` fails with
  /// [ExerciseDataException].
  Future<MuscleMapSceneAssets> loadMuscleMapScene(
    ExerciseSex sex, {
    String? rigName,
  }) async {
    if (rigName != null) {
      _validateRigName(rigName);
    }
    final anatomy = await loadAnatomy(sex);
    final targetRig = rigName ?? _validateRigName(anatomy.rig);
    final rigFuture = _loadMuscleMapRig(
      sex,
      targetRig,
      allowGripFallback: rigName == null,
    );
    final skinFuture = loadSkin(sex);

    late final ({ExerciseRig rig, String rigName}) rigResult;
    late final Uint8List skinBytes;
    await Future.wait([
      rigFuture.then((value) => rigResult = value),
      skinFuture.then((value) => skinBytes = value),
    ]);

    return MuscleMapSceneAssets(
      anatomy: anatomy,
      rig: rigResult.rig,
      rigName: rigResult.rigName,
      skinBytes: skinBytes,
    );
  }

  static String _validateRigName(String rigName) {
    try {
      return AnatomyParser.validateRigName(rigName);
    } on FormatException catch (e) {
      throw ExerciseDataException(e.message, cause: e);
    }
  }

  Future<({ExerciseRig rig, String rigName})> _loadMuscleMapRig(
    ExerciseSex sex,
    String targetRig, {
    required bool allowGripFallback,
  }) async {
    try {
      final rig = await loadRig(targetRig);
      return (rig: rig, rigName: targetRig);
    } on ExerciseDataException {
      if (!allowGripFallback || targetRig != 'body-palm-flat-${sex.key}') {
        rethrow;
      }
      final fallbackRig = 'body-grip-${sex.key}';
      final rig = await loadRig(fallbackRig);
      return (rig: rig, rigName: fallbackRig);
    }
  }

  /// Releases any resources held by this data source (e.g. HTTP clients).
  void dispose() {}
}
