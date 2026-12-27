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
import 'package:path/path.dart' as p;

/// Local filesystem [ExerciseDataSource] reading a directory with `catalog.json`,
/// `clips/`, `rigs/`, `equipment/`, and `skins/`.
class FileExerciseDataSource extends ExerciseDataSource {
  /// Creates a [FileExerciseDataSource] rooted at [rootDirectory].
  FileExerciseDataSource(
    this.rootDirectory, {
    this.verifyRigHash = true,
  });

  /// Root directory containing `catalog.json`, `clips/`, `rigs/`, `equipment/`, `skins/`.
  final Directory rootDirectory;

  /// Whether to verify `rigs/<rig>.bin` against `ClipHeader.rigHash`.
  final bool verifyRigHash;

  final Map<String, ExerciseRig> _rigCache = {};
  final Map<String, ExerciseEquipment> _equipmentCache = {};
  final Map<ExerciseSex, Uint8List> _skinCache = {};
  final Map<ExerciseSex, BodyAnatomy> _anatomyCache = {};

  @override
  Future<List<Exercise>> loadCatalog() async {
    final file = _file(['catalog.json']);
    if (!file.existsSync()) {
      throw ExerciseDataException('Catalog file not found: ${file.path}');
    }
    return CatalogParser.parseJson(await file.readAsString());
  }

  @override
  Future<ExerciseClip> loadClip(String exerciseId, ExerciseSex sex) async {
    final file = _file(['clips', '$exerciseId-${sex.key}.bin']);
    if (!file.existsSync()) {
      throw ExerciseDataException('Clip file not found: ${file.path}');
    }
    return Ttf1Parser.parseClip(await file.readAsBytes());
  }

  @override
  Future<ExerciseRig> loadRig(String rigName, {String? expectedSha256}) async {
    final cached = _rigCache[rigName];
    if (cached != null) {
      if (verifyRigHash &&
          expectedSha256 != null &&
          cached.sha256Hash != null &&
          cached.sha256Hash!.toLowerCase() != expectedSha256.toLowerCase()) {
        throw RigHashMismatchException(
          expected: expectedSha256,
          actual: cached.sha256Hash!,
        );
      }
      return cached;
    }

    final jsonFile = _file(['rigs', '$rigName.json']);
    final binFile = _file(['rigs', '$rigName.bin']);
    if (!jsonFile.existsSync() || !binFile.existsSync()) {
      throw ExerciseDataException(
        'Rig "$rigName" files missing under ${rootDirectory.path}',
      );
    }

    final jsonStr = await jsonFile.readAsString();
    final binBytes = await binFile.readAsBytes();
    final rig = RigParser.parse(
      headerJson: jsonStr,
      binary: binBytes,
      expectedSha256: verifyRigHash ? expectedSha256 : null,
    );
    _rigCache[rigName] = rig;
    return rig;
  }

  @override
  Future<ExerciseEquipment> loadEquipment(String name) async {
    final cached = _equipmentCache[name];
    if (cached != null) return cached;

    final jsonFile = _file(['equipment', '$name.json']);
    final binFile = _file(['equipment', '$name.bin']);
    if (!jsonFile.existsSync() || !binFile.existsSync()) {
      throw ExerciseDataException(
        'Equipment "$name" files missing under ${rootDirectory.path}',
      );
    }

    final jsonStr = await jsonFile.readAsString();
    final binBytes = await binFile.readAsBytes();
    final eq = EquipmentParser.parse(headerJson: jsonStr, binary: binBytes);
    _equipmentCache[name] = eq;
    return eq;
  }

  @override
  Future<Uint8List> loadSkin(ExerciseSex sex) async {
    final cached = _skinCache[sex];
    if (cached != null) return cached;

    final file = _file(['skins', '${sex.key}.jpg']);
    if (!file.existsSync()) {
      throw ExerciseDataException('Skin file not found: ${file.path}');
    }
    final bytes = await file.readAsBytes();
    _skinCache[sex] = bytes;
    return bytes;
  }

  @override
  Future<BodyAnatomy> loadAnatomy(ExerciseSex sex) async {
    final cached = _anatomyCache[sex];
    if (cached != null) return cached;

    final jsonFile = _file(['anatomy', '${sex.key}.json']);
    final binFile = _file(['anatomy', '${sex.key}.bin']);
    final BodyAnatomy anatomy;
    if (jsonFile.existsSync() && binFile.existsSync()) {
      final jsonStr = await jsonFile.readAsString();
      final binBytes = await binFile.readAsBytes();
      anatomy = AnatomyParser.parse(headerJson: jsonStr, binary: binBytes);
    } else {
      anatomy = await super.loadAnatomy(sex);
    }
    _anatomyCache[sex] = anatomy;
    return anatomy;
  }

  File _file(List<String> segments) {
    for (final segment in segments) {
      if (segment.isEmpty ||
          segment == '.' ||
          segment == '..' ||
          segment.contains('/') ||
          segment.contains(r'\')) {
        throw ExerciseDataException(
          'Refusing to resolve path outside root directory: "$segment"',
        );
      }
    }
    final joined = p.joinAll([rootDirectory.path, ...segments]);
    final rootAbs = p.normalize(p.absolute(rootDirectory.path));
    final targetAbs = p.normalize(p.absolute(joined));
    if (!p.isWithin(rootAbs, targetAbs)) {
      throw ExerciseDataException(
        'Refusing to resolve path outside root directory: "${segments.join('/')}"',
      );
    }
    return File(targetAbs);
  }
}
