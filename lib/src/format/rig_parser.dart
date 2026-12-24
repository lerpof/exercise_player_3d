import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:exercise_player_3d/src/format/ttf1_parser.dart';
import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:exercise_player_3d/src/models/exercise_rig.dart';

/// Exception thrown when a rig binary does not match the clip's expected `rigHash`.
class RigHashMismatchException implements Exception {
  /// Creates a [RigHashMismatchException].
  const RigHashMismatchException({
    required this.expected,
    required this.actual,
  });

  /// Expected lowercase hex SHA-256 hash declared in `ClipHeader.rigHash`.
  final String expected;

  /// Actual lowercase hex SHA-256 hash computed from `rigs/<rig>.bin`.
  final String actual;

  @override
  String toString() =>
      'RigHashMismatchException: expected SHA-256 $expected, got $actual';
}

/// Parser for shared body rig `.json` + `.bin` pairs.
abstract final class RigParser {
  /// Computes the lowercase hex SHA-256 hash of [rigBinary].
  static String computeSha256(Uint8List rigBinary) =>
      sha256.convert(rigBinary).toString();

  /// Parses `rigs/<name>.json` into a [RigHeader].
  static RigHeader parseHeader(String jsonSource) {
    final Object? decoded;
    try {
      decoded = jsonDecode(jsonSource);
    } on FormatException catch (e) {
      throw Ttf1FormatException('Invalid rig JSON: ${e.message}');
    }
    if (decoded is! Map<String, Object?>) {
      throw const Ttf1FormatException('Rig JSON must be an object');
    }
    return RigHeader(
      layout: Map<String, ByteSlice>.unmodifiable(
        parseLayoutMap(decoded['layout']),
      ),
      joints: List<String>.unmodifiable(
        parseStringList(decoded['joints'], 'joints'),
      ),
      counts: List<int>.unmodifiable(
        parseIntList(decoded['counts'], 'counts'),
      ),
      colors: List<int>.unmodifiable(
        parseIntList(decoded['colors'], 'colors'),
      ),
    );
  }

  /// Parses a rig from [headerJson] and [binary] bytes.
  ///
  /// When [expectedSha256] is provided, verifies the SHA-256 digest of [binary]
  /// and throws [RigHashMismatchException] on mismatch.
  static ExerciseRig parse({
    required String headerJson,
    required Uint8List binary,
    String? expectedSha256,
  }) {
    String? actualHash;
    if (expectedSha256 != null) {
      actualHash = computeSha256(binary);
      if (actualHash.toLowerCase() != expectedSha256.toLowerCase()) {
        throw RigHashMismatchException(
          expected: expectedSha256,
          actual: actualHash,
        );
      }
    }

    final header = parseHeader(headerJson);
    final layout = header.layout;
    final weld = readUint16Slice(binary, layout, 'weld');
    final uv = readUint16Slice(binary, layout, 'uv');
    final indices = readUint16Slice(binary, layout, 'indices');
    final spans = readUint8Slice(binary, layout, 'spans');
    final bones = readUint8Slice(binary, layout, 'bones');
    final bind = readFloat32Slice(binary, layout, 'bind');

    if (uv.length != weld.length * 2) {
      throw const Ttf1FormatException('Rig uv length must be 2 * weld length');
    }
    if (bind.length != bones.length * 4) {
      throw const Ttf1FormatException(
        'Rig bind length must be 4 * bones length',
      );
    }

    return ExerciseRig(
      header: header,
      weld: weld,
      uv: uv,
      indices: indices,
      spans: spans,
      bones: bones,
      bind: bind,
      sha256Hash: actualHash,
    );
  }
}
