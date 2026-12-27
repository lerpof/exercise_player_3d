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
import 'package:flutter/services.dart';

/// Bundled Flutter asset [ExerciseDataSource] backed by an [AssetBundle].
class AssetExerciseDataSource extends ExerciseDataSource {
  /// Creates an [AssetExerciseDataSource] reading from [prefix] inside [bundle].
  ///
  /// For example, with `prefix: 'assets/exercises'`, clips are loaded from
  /// `assets/exercises/clips/<id>-<sex>.bin`.
  AssetExerciseDataSource({
    this.prefix = 'assets/exercises',
    AssetBundle? bundle,
    this.verifyRigHash = true,
  }) : _bundle = bundle ?? rootBundle;

  /// Asset path prefix without a trailing slash.
  final String prefix;

  /// Whether to verify `rigs/<rig>.bin` against `ClipHeader.rigHash`.
  final bool verifyRigHash;

  final AssetBundle _bundle;
  final Map<String, ExerciseRig> _rigCache = {};
  final Map<String, ExerciseEquipment> _equipmentCache = {};
  final Map<ExerciseSex, Uint8List> _skinCache = {};
  final Map<ExerciseSex, BodyAnatomy> _anatomyCache = {};

  String _key(String relative) => prefix.isEmpty
      ? relative
      : '${prefix.replaceAll(RegExp(r'/+$'), '')}/$relative';

  Future<Uint8List> _loadBytes(String relative) async {
    final key = _key(relative);
    try {
      final data = await _bundle.load(key);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } on Object catch (e) {
      throw ExerciseDataException('Failed to load asset "$key"', cause: e);
    }
  }

  Future<String> _loadString(String relative) async {
    final key = _key(relative);
    try {
      return await _bundle.loadString(key);
    } on Object catch (e) {
      throw ExerciseDataException('Failed to load asset "$key"', cause: e);
    }
  }

  @override
  Future<List<Exercise>> loadCatalog() async {
    return CatalogParser.parseJson(await _loadString('catalog.json'));
  }

  @override
  Future<ExerciseClip> loadClip(String exerciseId, ExerciseSex sex) async {
    final bytes = await _loadBytes('clips/$exerciseId-${sex.key}.bin');
    return Ttf1Parser.parseClip(bytes);
  }

  @override
  Future<ExerciseRig> loadRig(String rigName, {String? expectedSha256}) async {
    final cached = _rigCache[rigName];
    if (cached != null) return cached;

    final jsonStr = await _loadString('rigs/$rigName.json');
    final binBytes = await _loadBytes('rigs/$rigName.bin');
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

    final jsonStr = await _loadString('equipment/$name.json');
    final binBytes = await _loadBytes('equipment/$name.bin');
    final eq = EquipmentParser.parse(headerJson: jsonStr, binary: binBytes);
    _equipmentCache[name] = eq;
    return eq;
  }

  @override
  Future<Uint8List> loadSkin(ExerciseSex sex) async {
    final cached = _skinCache[sex];
    if (cached != null) return cached;

    final bytes = await _loadBytes('skins/${sex.key}.jpg');
    _skinCache[sex] = bytes;
    return bytes;
  }

  @override
  Future<BodyAnatomy> loadAnatomy(ExerciseSex sex) async {
    final cached = _anatomyCache[sex];
    if (cached != null) return cached;

    final String jsonStr;
    final Uint8List binBytes;
    try {
      jsonStr = await _loadString('anatomy/${sex.key}.json');
      binBytes = await _loadBytes('anatomy/${sex.key}.bin');
    } on ExerciseDataException {
      final fallback = await super.loadAnatomy(sex);
      _anatomyCache[sex] = fallback;
      return fallback;
    }

    final anatomy = AnatomyParser.parse(headerJson: jsonStr, binary: binBytes);
    _anatomyCache[sex] = anatomy;
    return anatomy;
  }
}
