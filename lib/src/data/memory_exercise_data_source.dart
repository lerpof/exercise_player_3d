import 'dart:typed_data';

import 'package:exercise_player_3d/src/data/exercise_data_source.dart';
import 'package:exercise_player_3d/src/format/anatomy_parser.dart';
import 'package:exercise_player_3d/src/format/equipment_parser.dart';
import 'package:exercise_player_3d/src/format/rig_parser.dart';
import 'package:exercise_player_3d/src/format/ttf1_parser.dart';
import 'package:exercise_player_3d/src/models/body_anatomy.dart';
import 'package:exercise_player_3d/src/models/exercise.dart';
import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:exercise_player_3d/src/models/exercise_equipment.dart';
import 'package:exercise_player_3d/src/models/exercise_rig.dart';

/// In-memory [ExerciseDataSource] ideal for unit tests and custom preloaded buffers.
class MemoryExerciseDataSource extends ExerciseDataSource {
  /// Creates an in-memory data source.
  ///
  /// Clips are keyed by `'<exerciseId>-<sex>'` (e.g. `'barbell-bench-press-male'`).
  MemoryExerciseDataSource({
    List<Exercise> catalog = const [],
    Map<String, Uint8List> clips = const {},
    Map<String, ({String json, Uint8List bin})> rigs = const {},
    Map<String, ({String json, Uint8List bin})> equipment = const {},
    Map<ExerciseSex, Uint8List> skins = const {},
    Map<ExerciseSex, ({String json, Uint8List bin})> anatomy = const {},
  })  : _catalog = List<Exercise>.unmodifiable(catalog),
        _clips = Map<String, Uint8List>.from(clips),
        _rigs = Map<String, ({String json, Uint8List bin})>.from(rigs),
        _equipment =
            Map<String, ({String json, Uint8List bin})>.from(equipment),
        _skins = Map<ExerciseSex, Uint8List>.from(skins),
        _anatomy = Map<ExerciseSex, ({String json, Uint8List bin})>.from(
          anatomy,
        );

  final List<Exercise> _catalog;
  final Map<String, Uint8List> _clips;
  final Map<String, ({String json, Uint8List bin})> _rigs;
  final Map<String, ({String json, Uint8List bin})> _equipment;
  final Map<ExerciseSex, Uint8List> _skins;
  final Map<ExerciseSex, ({String json, Uint8List bin})> _anatomy;
  final Map<ExerciseSex, BodyAnatomy> _anatomyCache = {};

  @override
  Future<List<Exercise>> loadCatalog() async => _catalog;

  @override
  Future<ExerciseClip> loadClip(String exerciseId, ExerciseSex sex) async {
    final key = '$exerciseId-${sex.key}';
    final bytes = _clips[key];
    if (bytes == null) {
      throw ExerciseDataException(
        'Clip "$key" not found in memory data source',
      );
    }
    return Ttf1Parser.parseClip(bytes);
  }

  @override
  Future<ExerciseRig> loadRig(String rigName, {String? expectedSha256}) async {
    final pair = _rigs[rigName];
    if (pair == null) {
      throw ExerciseDataException(
        'Rig "$rigName" not found in memory data source',
      );
    }
    return RigParser.parse(
      headerJson: pair.json,
      binary: pair.bin,
      expectedSha256: expectedSha256,
    );
  }

  @override
  Future<ExerciseEquipment> loadEquipment(String name) async {
    final pair = _equipment[name];
    if (pair == null) {
      throw ExerciseDataException(
        'Equipment "$name" not found in memory data source',
      );
    }
    return EquipmentParser.parse(headerJson: pair.json, binary: pair.bin);
  }

  @override
  Future<Uint8List> loadSkin(ExerciseSex sex) async {
    final bytes = _skins[sex];
    if (bytes == null) {
      throw ExerciseDataException(
        'Skin "${sex.key}" not found in memory data source',
      );
    }
    return bytes;
  }

  @override
  Future<BodyAnatomy> loadAnatomy(ExerciseSex sex) async {
    final cached = _anatomyCache[sex];
    if (cached != null) return cached;

    final pair = _anatomy[sex];
    final anatomy = pair != null
        ? AnatomyParser.parse(headerJson: pair.json, binary: pair.bin)
        : await super.loadAnatomy(sex);
    _anatomyCache[sex] = anatomy;
    return anatomy;
  }
}
