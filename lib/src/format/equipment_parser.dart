import 'dart:convert';
import 'dart:typed_data';

import 'package:exercise_player_3d/src/format/ttf1_parser.dart';
import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:exercise_player_3d/src/models/exercise_equipment.dart';

/// Parser for shared equipment `.json` + `.bin` mesh pairs.
abstract final class EquipmentParser {
  /// Parses `equipment/<name>.json` into an [EquipmentHeader].
  static EquipmentHeader parseHeader(String jsonSource) {
    final Object? decoded;
    try {
      decoded = jsonDecode(jsonSource);
    } on FormatException catch (e) {
      throw Ttf1FormatException('Invalid equipment JSON: ${e.message}');
    }
    if (decoded is! Map<String, Object?>) {
      throw const Ttf1FormatException('Equipment JSON must be an object');
    }
    return EquipmentHeader(
      layout: Map<String, ByteSlice>.unmodifiable(
        parseLayoutMap(decoded['layout']),
      ),
      counts: List<int>.unmodifiable(
        parseIntList(decoded['counts'], 'counts'),
      ),
      colors: List<int>.unmodifiable(
        parseIntList(decoded['colors'], 'colors'),
      ),
    );
  }

  /// Parses an [ExerciseEquipment] mesh from [headerJson] and [binary] bytes.
  static ExerciseEquipment parse({
    required String headerJson,
    required Uint8List binary,
  }) {
    final header = parseHeader(headerJson);
    final layout = header.layout;
    final positions = readFloat32Slice(binary, layout, 'positions');
    final normals = readFloat32Slice(binary, layout, 'normals');
    final indices = readUint16Slice(binary, layout, 'indices');

    if (positions.length % 3 != 0 || normals.length != positions.length) {
      throw const Ttf1FormatException(
        'Equipment positions and normals must have matching 3-float stride',
      );
    }

    return ExerciseEquipment(
      header: header,
      positions: positions,
      normals: normals,
      indices: indices,
    );
  }
}
