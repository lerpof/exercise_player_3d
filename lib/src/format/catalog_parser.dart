import 'dart:convert';
import 'dart:typed_data';

import 'package:exercise_player_3d/src/format/ttf1_parser.dart';
import 'package:exercise_player_3d/src/models/exercise.dart';

/// Parser for `catalog.json`.
abstract final class CatalogParser {
  /// Parses a UTF-8 JSON string containing the exercise catalog array.
  static List<Exercise> parseJson(String jsonSource) {
    final Object? decoded;
    try {
      decoded = jsonDecode(jsonSource);
    } on FormatException catch (e) {
      throw Ttf1FormatException('Invalid catalog JSON: ${e.message}');
    }
    if (decoded is! List<Object?>) {
      throw const Ttf1FormatException('Catalog JSON must be a top-level array');
    }
    return List<Exercise>.unmodifiable(
      decoded.map((item) {
        if (item is! Map<String, Object?>) {
          throw const Ttf1FormatException(
            'Catalog entry must be a JSON object',
          );
        }
        return Exercise.fromJson(item);
      }),
    );
  }

  /// Parses raw UTF-8 [bytes] of `catalog.json`.
  static List<Exercise> parseBytes(Uint8List bytes) =>
      parseJson(utf8.decode(bytes));
}
